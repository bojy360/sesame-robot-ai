import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';
import 'brain/shallow_brain.dart';
import 'home_page.dart';
import 'memory/memory_page.dart';
import 'notice/notice_forwarder.dart';
import 'notice/wechat_notice.dart';
import 'memory/mind_store.dart';
import 'settings/backup_service.dart';
import 'settings/settings_page.dart';
import 'vision/robot_eyes.dart';

void main() => runApp(const SesameApp());

class SesameApp extends StatelessWidget {
  const SesameApp({super.key, this.showModel = true});

  /// Disabled in widget tests, where no WebView platform is available.
  final bool showModel;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: '小蛛机器人',
    debugShowCheckedModeBanner: false,
    theme: _theme(),
    home: AppShell(showModel: showModel),
  );

  /// Every page's navigation bar: centred title, 15 pt.
  static ThemeData _theme() {
    final base = ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xfff28c28),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    );
    return base.copyWith(
      appBarTheme: AppBarTheme(
        centerTitle: true,
        titleTextStyle: base.textTheme.titleLarge?.copyWith(
          fontSize: 15,
          color: base.colorScheme.onSurface,
        ),
      ),
    );
  }
}

/// Bottom-tab shell (首页 / 记忆 / 设置). Owns the BLE link and the shallow
/// brain for the app's lifetime, and on Android forwards WeChat messages to
/// the robot while it is connected.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.showModel = true});

  final bool showModel;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  final _ble = BleRobotController();
  final _brain = ShallowBrain();
  late final _eyes = RobotEyes(ble: _ble, brain: _brain);
  NoticeForwarder? _notices;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _brain
      ..sight = _eyes.sense
      ..init().then((_) => BackupService.shared.maybeAutoBackup());
    _eyes.init();
    // The stream only carries messages once notification access is granted.
    if (WechatNoticeSource.supported) {
      _notices = NoticeForwarder(
        canSend: () => _ble.connected && _ble.supportsNotice,
        send: (bitmap, {command}) => _ble.showNotice(bitmap, command: command),
      )..listen(WechatNoticeSource.notices());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notices?.dispose();
    _eyes.dispose();
    _brain.dispose();
    _ble.dispose();
    super.dispose();
  }

  /// Leaving the app is a good moment for an automatic backup (after the
  /// brain has saved the memory).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      MindStore.shared.flush().then(
        (_) => BackupService.shared.maybeAutoBackup(),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(
      index: _tab,
      children: [
        HomePage(
          ble: _ble,
          brain: _brain,
          eyes: _eyes,
          showModel: widget.showModel,
          visible: _tab == 0,
        ),
        MemoryPage(brain: _brain),
        SettingsPage(brain: _brain, eyes: _eyes),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab,
      onDestinationSelected: (index) => setState(() => _tab = index),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home_rounded),
          label: '首页',
        ),
        NavigationDestination(
          icon: Icon(Icons.psychology_alt_outlined),
          selectedIcon: Icon(Icons.psychology_alt_rounded),
          label: '记忆',
        ),
        NavigationDestination(
          icon: Icon(Icons.settings_outlined),
          selectedIcon: Icon(Icons.settings_rounded),
          label: '设置',
        ),
      ],
    ),
  );
}
