import 'dart:async';

import '../ble/ble_robot_controller.dart';
import '../home_page.dart';
import 'agent_tool.dart';

/// Tools for the robot's camera: the bubble on the home page and the VR
/// view. [goHome] leaves the chat for the home tab first, so what opens is
/// in view; the chat goes on in the background.
List<AgentTool> cameraTools({
  required BleRobotController ble,
  required HomeRemote home,
  required Future<void> Function() goHome,
}) {
  String? notReady() => ble.connected ? null : '蓝牙没连上，要主人先连接机器人';

  return [
    AgentTool(
      name: 'open_camera',
      description:
          '回到首页，打开机器人摄像头的实时画面（首页上方的小窗）。'
          '需要蓝牙已连接，手机和机器人在同一 Wi-Fi。打开后主人会离开对话页。',
      run: (_) async {
        if (notReady() case final reason?) {
          return AgentToolResult.failed('打开摄像头', reason);
        }
        await goHome();
        if (!home.openCamera()) {
          return const AgentToolResult.failed('打开摄像头', '首页还没准备好');
        }
        return const AgentToolResult.ok('打开摄像头');
      },
    ),
    AgentTool(
      name: 'close_camera',
      description: '关闭首页的摄像头小窗。',
      run: (_) async {
        if (!home.cameraOpen) {
          return const AgentToolResult.ok('摄像头本来就关着', {'was_open': false});
        }
        home.closeCamera();
        return const AgentToolResult.ok('关闭摄像头', {'was_open': true});
      },
    ),
    AgentTool(
      name: 'open_vr',
      description:
          '进入 VR 模式：横屏全屏、左右分屏显示摄像头画面，放进手机 VR 眼镜后，'
          '云台跟着头转。点屏幕把当前方向设为正前方，返回键退出。'
          '需要蓝牙已连接；头部追踪只在 Android 上有。打开后主人会离开对话页。',
      run: (_) async {
        if (notReady() case final reason?) {
          return AgentToolResult.failed('VR 模式', reason);
        }
        await goHome();
        if (!home.attached) {
          return const AgentToolResult.failed('VR 模式', '首页还没准备好');
        }
        // Ends only when the VR view is closed, so it is not awaited.
        unawaited(home.openVr());
        return AgentToolResult.ok('进入 VR 模式', {
          'gimbal': ble.supportsGimbal,
          if (!ble.supportsGimbal) 'note': '固件不支持云台，画面不会跟着头转',
        });
      },
    ),
  ];
}
