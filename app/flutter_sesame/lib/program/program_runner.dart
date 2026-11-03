import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';

/// Plays firmware motions one after another. A new command interrupts the
/// running motion, so each next one waits for the robot to report that it is
/// idle (`status`).
class ProgramRunner extends ChangeNotifier {
  ProgramRunner(this.ble, {this.poll = const Duration(milliseconds: 500)});

  final BleRobotController ble;

  /// How often a running motion checks whether the robot is done. The first
  /// check also waits this long, so the robot has started the motion by then.
  final Duration poll;

  /// The command being played; null when idle.
  String? current;

  bool get running => current != null;

  int _run = 0;

  /// Plays [commands] in order. Throws when the robot fails, after asking it
  /// to stop; ends quietly after [stop].
  Future<void> run(List<String> commands) async {
    if (running) return;
    final run = ++_run;
    try {
      for (final command in commands) {
        current = command;
        notifyListeners();
        await ble.control(command: command);
        while (true) {
          await Future<void>.delayed(poll);
          if (run != _run) return;
          // A long motion outlasts the shallow brain's patience; it must not
          // take the body between two blocks.
          ble.lastMotionAt = DateTime.now();
          final robot = (await ble.status())['currentCommand'];
          if (run != _run) return;
          if (robot == null || robot == 'stop') break;
        }
      }
    } catch (_) {
      if (run != _run) return;
      if (ble.connected) {
        unawaited(ble.control(command: 'stop').catchError((_) {}));
      }
      rethrow;
    } finally {
      if (run == _run) {
        current = null;
        notifyListeners();
      }
    }
  }

  /// Ends the program and stops the robot.
  Future<void> stop() async {
    _run++;
    current = null;
    notifyListeners();
    await ble.control(command: 'stop');
  }
}
