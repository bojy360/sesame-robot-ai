import 'package:flutter/material.dart';
import 'package:flutter_sesame/agent/agent_tool.dart';
import 'package:flutter_sesame/agent/camera_tools.dart';
import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_sesame/brain/shallow_brain.dart';
import 'package:flutter_sesame/camera/camera_popover.dart';
import 'package:flutter_sesame/home_page.dart';
import 'package:flutter_sesame/settings/robot_mode.dart';
import 'package:flutter_sesame/vr/vr_camera_page.dart';
import 'package:flutter_test/flutter_test.dart';

/// Looks connected without a robot; nothing is sent.
class _Ble extends BleRobotController {
  _Ble({required this.isConnected});

  bool isConnected;

  @override
  bool get connected => isConnected;

  @override
  bool get supportsGimbal => false;
}

void main() {
  late _Ble ble;
  late HomeRemote home;
  late List<AgentTool> tools;
  var wentHome = 0;

  Future<AgentToolResult> call(WidgetTester tester, String name) async {
    final result = await tester.runAsync(() => runAgentTool(tools, name, ''));
    await tester.pump();
    return result!;
  }

  setUp(() {
    RobotModeStore.shared.value = RobotMode.gimbal;
    ble = _Ble(isConnected: true);
    home = HomeRemote();
    wentHome = 0;
    tools = cameraTools(ble: ble, home: home, goHome: () async => wentHome++);
  });

  tearDown(() {
    RobotModeStore.shared.value = RobotMode.motion;
  });

  Future<void> pumpHome(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      home: HomePage(
        ble: ble,
        brain: ShallowBrain(),
        showModel: false,
        remote: home,
      ),
    ),
  );

  testWidgets('opens and closes the camera bubble on the home page', (
    tester,
  ) async {
    await pumpHome(tester);
    expect(find.byType(CameraPopover), findsNothing);

    final opened = await call(tester, 'open_camera');
    expect(opened.ok, isTrue);
    expect(wentHome, 1);
    expect(home.cameraOpen, isTrue);
    expect(find.byType(CameraPopover), findsOneWidget);

    expect((await call(tester, 'close_camera')).label, '关闭摄像头');
    expect(find.byType(CameraPopover), findsNothing);
    expect((await call(tester, 'close_camera')).label, '摄像头本来就关着');
  });

  testWidgets('VR closes the bubble and brings it back after', (tester) async {
    await pumpHome(tester);
    await call(tester, 'open_camera');

    final vr = await call(tester, 'open_vr');
    expect(vr.ok, isTrue);
    expect(vr.data['gimbal'], isFalse);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(VrCameraPage), findsOneWidget);
    expect(home.cameraOpen, isFalse);

    // Full screen without a back button: the system back pops it.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // open_vr was started outside fake time, so is what follows the pop.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    expect(find.byType(VrCameraPage), findsNothing);
    expect(home.cameraOpen, isTrue);
    await call(tester, 'close_camera');
  });

  testWidgets('without Bluetooth nothing opens', (tester) async {
    await pumpHome(tester);
    ble.isConnected = false;
    for (final name in ['open_camera', 'open_vr']) {
      final result = await call(tester, name);
      expect(result.ok, isFalse, reason: name);
      expect(result.error, contains('蓝牙'));
    }
    expect(wentHome, 0);
    expect(find.byType(CameraPopover), findsNothing);
  });

  testWidgets('fails when the home page is not built', (tester) async {
    await tester.pumpWidget(const SizedBox());
    for (final name in ['open_camera', 'open_vr']) {
      expect((await call(tester, name)).error, '首页还没准备好');
    }
  });
}
