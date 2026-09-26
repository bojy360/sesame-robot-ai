import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';
import 'control_page.dart';
import 'home_page.dart';

void main() => runApp(const SesameApp());

class SesameApp extends StatelessWidget {
  const SesameApp({super.key, this.showModel = true});

  /// Disabled in widget tests, where no WebView platform is available.
  final bool showModel;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Sesame 控制器',
    debugShowCheckedModeBanner: false,
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(
        seedColor: const Color(0xfff28c28),
        brightness: Brightness.dark,
      ),
      useMaterial3: true,
    ),
    home: AppShell(showModel: showModel),
  );
}

/// Bottom-tab shell. Owns the BLE link so it survives tab switches.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.showModel = true});

  final bool showModel;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _ble = BleRobotController();
  int _index = 0;

  @override
  void dispose() {
    _ble.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: IndexedStack(
      index: _index,
      children: [
        HomePage(ble: _ble, showModel: widget.showModel, active: _index == 0),
        ControlPage(ble: _ble, active: _index == 1),
      ],
    ),
    bottomNavigationBar: NavigationBar(
      selectedIndex: _index,
      onDestinationSelected: (index) => setState(() => _index = index),
      destinations: const [
        NavigationDestination(
          // Labels are always shown; an empty tooltip disables the popup
          // that could appear on launch when the WebView moves focus.
          tooltip: '',
          icon: Icon(Icons.home_outlined),
          selectedIcon: Icon(Icons.home),
          label: '首页',
        ),
        NavigationDestination(
          tooltip: '',
          icon: Icon(Icons.gamepad_outlined),
          selectedIcon: Icon(Icons.gamepad),
          label: '控制',
        ),
      ],
    ),
  );
}
