import 'package:flutter/material.dart';

import 'ble/ble_robot_controller.dart';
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

/// Single-page shell. Owns the BLE link for the app's lifetime.
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.showModel = true});

  final bool showModel;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _ble = BleRobotController();

  @override
  void dispose() {
    _ble.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      HomePage(ble: _ble, showModel: widget.showModel);
}
