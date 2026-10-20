import '../ble/ble_robot_controller.dart';
import '../brain/shallow_brain.dart';
import '../desk/desk_pet_link.dart';
import '../home_page.dart';
import '../vision/robot_eyes.dart';
import 'agent_tool.dart';
import 'camera_tools.dart';
import 'paint_tools.dart';
import 'settings_tools.dart';

/// Everything the app lets an agent do: the in-app chat (DeepSeek) and
/// outside AIs through the external skill (MCP) share this one list.
List<AgentTool> appAgentTools({
  required BleRobotController ble,
  required ShallowBrain brain,
  required HomeRemote home,
  required Future<void> Function() goHome,
  RobotEyes? eyes,
  DeskPetLink? desk,
  bool wechatSupported = false,
}) => [
  ...paintTools(),
  ...cameraTools(ble: ble, home: home, goHome: goHome),
  ...settingsTools(
    brain: brain,
    eyes: eyes,
    desk: desk,
    wechatSupported: wechatSupported,
  ),
];
