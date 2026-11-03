import 'dart:async';

import 'package:flutter/foundation.dart';

import '../ble/ble_robot_controller.dart';

/// How long a motion may run in a program before it is stopped. The firmware's
/// default turn is 10 cycles (about 22 s, far more than one bend); this ends
/// it after 3 cycles at the default timing, with all feet down. At most 40
/// degrees of hip travel per cycle, so about a quarter turn after slip;
/// tune it on the robot.
const programLimits = {'left': Duration(milliseconds: 6600)};

/// Plays firmware motions one after another. A new command interrupts the
/// running motion, so each next one waits for the robot to report that it is
/// idle (`status`).
class ProgramRunner extends ChangeNotifier {
  ProgramRunner(
    this.ble, {
    this.poll = const Duration(milliseconds: 500),
    this.limits = programLimits,
  });

  final BleRobotController ble;

  /// Motions stopped early, by command name.
  final Map<String, Duration> limits;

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
        final elapsed = Stopwatch()..start();
        var limit = limits[command];
        while (true) {
          final left = limit == null ? poll : limit - elapsed.elapsed;
          await Future<void>.delayed(left < poll ? left : poll);
          if (run != _run) return;
          // A long motion outlasts the shallow brain's patience; it must not
          // take the body between two blocks.
          ble.lastMotionAt = DateTime.now();
          if (limit != null && elapsed.elapsed >= limit) {
            limit = null;
            // The robot reports idle at once while it eases to stand; the
            // next poll gives it that time before the next block.
            await ble.control(command: 'stop');
            if (run != _run) return;
            continue;
          }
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
