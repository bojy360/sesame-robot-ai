import 'package:flutter/material.dart';

import 'agent/app_tools.dart';
import 'agent/mcp_server.dart';
import 'ble/ble_robot_controller.dart';
import 'brain/doodle.dart';
import 'brain/shallow_brain.dart';
import 'cloud/deepseek_chat.dart';
import 'cloud/deepseek_chat_page.dart';
import 'desk/desk_pet_link.dart';
import 'home_page.dart';
import 'memory/memory_page.dart';
import 'notice/notice_forwarder.dart';
import 'notice/wechat_notice.dart';
import 'memory/mind_store.dart';
import 'settings/backup_service.dart';
import 'settings/settings_page.dart';
import 'sketch/pixel_sketch.dart';
import 'sketch/sketch_page.dart';
import 'ui/ui.dart';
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
    theme: AppTheme.dark(),
    home: AppShell(showModel: showModel),
  );
}

/// Bottom-tab shell (首页 / 记忆 / 画板 / 设置, with the agent chat button in
/// the middle). Owns the BLE link, the shallow brain and the agent chat for
/// the app's lifetime, and on Android forwards WeChat messages to the robot
/// while it is connected.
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
  late final _desk = DeskPetLink(brain: _brain);
  NoticeForwarder? _notices;
  NoticeForwarder? _deskNotices;
  final _sketch = PixelSketch();
  final _openedDoodle = ValueNotifier<Doodle?>(null);

  /// The chat that can operate the app; kept between visits.
  late final _tools = appAgentTools(
    ble: _ble,
    brain: _brain,
    home: _home,
    goHome: _goHome,
    eyes: _eyes,
    desk: _desk,
    wechatSupported: WechatNoticeSource.supported,
  );
  late final _agent = DeepSeekChat(brain: _brain, tools: _tools);

  /// The same tools for outside AIs (MCP on the LAN), when switched on.
  late final _skill = SkillServer(tools: () => _tools);
  final _home = HomeRemote();
  int _tab = 0;

  static const _sketchTab = 2;

  /// The navigation bar's middle slot opens the agent chat instead of a tab.
  static const _agentSlot = 2;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _brain
      ..sight = _eyes.sense
      ..init().then((_) {
        BackupService.shared.maybeAutoBackup();
        if (mounted) _desk.init();
      });
    _eyes.init();
    _skill.load();
    // The stream only carries messages once notification access is granted.
    if (WechatNoticeSource.supported) {
      // One platform stream (a broadcast stream), two independent targets:
      // the robot over BLE and the desktop pet over Wi-Fi.
      final notices = WechatNoticeSource.notices();
      _notices = NoticeForwarder(
        canSend: () => _ble.connected && _ble.supportsNotice,
        send: (notice, {command}) =>
            _ble.showNotice(notice.bitmap, command: command),
      )..listen(notices);
      _deskNotices = NoticeForwarder(
        canSend: () => _desk.canSendNotice,
        send: _desk.sendNotice,
      )..listen(notices);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notices?.dispose();
    _deskNotices?.dispose();
    _desk.dispose();
    _eyes.dispose();
    _brain.dispose();
    _ble.dispose();
    _sketch.dispose();
    _openedDoodle.dispose();
    _agent.dispose();
    _skill.dispose();
    super.dispose();
  }

  /// Leaving the app is a good moment for an automatic backup (after the
  /// brain has saved the memory).
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _skill.setForeground(true);
    if (state == AppLifecycleState.paused) _skill.setForeground(false);
    if (state == AppLifecycleState.paused) {
      MindStore.shared.flush().then(
        (_) => BackupService.shared.maybeAutoBackup(),
      );
    }
  }

  /// The robot's picture from the home page: over to the 画板 tab, which
  /// replays it stroke by stroke (the same picture again replays too).
  void _openDoodle(Doodle doodle) {
    _openedDoodle
      ..value = null
      ..value = doodle;
    setState(() => _tab = _sketchTab);
  }

  /// Leaves whatever page is on top (the agent chat) for the home tab.
  Future<void> _goHome() async {
    if (!mounted) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
    if (_tab != 0) setState(() => _tab = 0);
    await WidgetsBinding.instance.endOfFrame;
  }

  void _openAgent() => Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => DeepSeekChatPage(chat: _agent)),
  );

  void _onDestination(int slot) {
    if (slot == _agentSlot) {
      _openAgent();
      return;
    }
    setState(() => _tab = slot > _agentSlot ? slot - 1 : slot);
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
          onOpenDoodle: _openDoodle,
          sketch: _sketch,
          remote: _home,
        ),
        MemoryPage(brain: _brain),
        SketchPage(sketch: _sketch, doodle: _openedDoodle),
        SettingsPage(brain: _brain, eyes: _eyes, desk: _desk, skill: _skill),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _tab >= _agentSlot ? _tab + 1 : _tab,
      onDestinationSelected: _onDestination,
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
          icon: _AgentButton(),
          label: '小蛛',
          tooltip: '和小蛛说',
        ),
        NavigationDestination(
          icon: Icon(Icons.brush_outlined),
          selectedIcon: Icon(Icons.brush_rounded),
          label: '画板',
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

/// The raised round button in the middle of the navigation bar.
class _AgentButton extends StatelessWidget {
  const _AgentButton();

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(color: colors.primary, shape: BoxShape.circle),
      child: Icon(Icons.forum_rounded, color: colors.onPrimary, size: 22),
    );
  }
}
