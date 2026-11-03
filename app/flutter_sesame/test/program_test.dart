import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_sesame/program/program_page.dart';
import 'package:flutter_sesame/program/program_runner.dart';
import 'package:flutter_sesame/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// A connected robot: a sent motion runs until the test ends it, and a new
/// command replaces it, like the firmware's motion queue.
class _FakeRobot extends BleRobotController {
  String current = 'stop';
  bool online = true;
  bool statusFails = false;
  final sent = <String>[];

  @override
  bool get connected => online;

  @override
  Future<void> control({
    String? command,
    String? face,
    bool own = false,
  }) async {
    if (!online) throw StateError('蓝牙机器人未连接');
    if (command != null) {
      sent.add(command);
      current = command;
    }
  }

  @override
  Future<Map<String, dynamic>> status() async {
    if (statusFails) throw StateError('机器人未响应');
    return {'currentCommand': current};
  }
}

void main() {
  const poll = Duration(milliseconds: 10);

  group('ProgramRunner', () {
    late _FakeRobot robot;
    late ProgramRunner runner;

    Future<void> tick() => Future<void>.delayed(poll * 3);

    setUp(() {
      robot = _FakeRobot();
      runner = ProgramRunner(robot, poll: poll);
    });

    test('sends the next motion only when the robot is idle', () async {
      final done = runner.run(['wave', 'forward', 'left']);
      await tick();
      expect(robot.sent, ['wave']);
      expect(runner.current, 'wave');

      robot.current = 'stop';
      await tick();
      expect(robot.sent, ['wave', 'forward']);
      expect(runner.current, 'forward');

      robot.current = 'stop';
      await tick();
      robot.current = 'stop';
      await done;
      expect(robot.sent, ['wave', 'forward', 'left']);
      expect(runner.running, isFalse);
    });

    test('a limited motion is stopped, then the next one runs', () async {
      runner = ProgramRunner(robot, poll: poll, limits: {'left': poll * 3});
      final done = runner.run(['left', 'wave']);
      await Future<void>.delayed(poll);
      expect(robot.sent, ['left']);
      await Future<void>.delayed(poll * 6);
      expect(robot.sent, ['left', 'stop', 'wave']);
      robot.current = 'stop';
      await done;
      expect(robot.sent, ['left', 'stop', 'wave']);
    });

    test('forward and the turn are cut to 4 s, the wave is not', () {
      expect(programLimits, {
        'forward': const Duration(seconds: 4),
        'left': const Duration(seconds: 4),
      });
    });

    test('keeps the shallow brain away during a long motion', () async {
      final done = runner.run(['left']);
      robot.lastMotionAt = DateTime(2000);
      await tick();
      expect(robot.lastMotionAt!.year, greaterThan(2000));
      robot.current = 'stop';
      await done;
    });

    test('stop ends the program and stops the robot', () async {
      final done = runner.run(['forward', 'wave']);
      await tick();
      await runner.stop();
      expect(runner.running, isFalse);
      await done;
      await tick();
      expect(robot.sent, ['forward', 'stop']);
    });

    test('a failed status stops the robot and reports the error', () async {
      final done = runner.run(['forward', 'wave']);
      robot.statusFails = true;
      await expectLater(done, throwsStateError);
      expect(robot.sent, ['forward', 'stop']);
      expect(runner.running, isFalse);
    });

    test('a lost link ends the program without sending', () async {
      final done = runner.run(['forward', 'wave']);
      await Future<void>.delayed(Duration.zero);
      robot
        ..online = false
        ..statusFails = true;
      await expectLater(done, throwsStateError);
      expect(robot.sent, ['forward']);
      expect(runner.running, isFalse);
    });
  });

  group('ProgramPage', () {
    Widget app(BleRobotController ble) => MaterialApp(
      theme: AppTheme.dark(),
      home: ProgramPage(ble: ble, poll: poll),
    );

    Future<void> longPressDrag(
      WidgetTester tester,
      String label,
      Offset by,
    ) async {
      final gesture = await tester.startGesture(
        tester.getCenter(find.text(label)),
      );
      await tester.pump(kLongPressTimeout + const Duration(milliseconds: 50));
      await gesture.moveBy(by);
      await tester.pump(const Duration(milliseconds: 500));
      await gesture.up();
      await tester.pumpAndSettle();
    }

    List<String> order(WidgetTester tester) {
      final labels = ['前进', '转弯', '挥手'];
      labels.sort(
        (a, b) => tester
            .getCenter(find.text(a))
            .dx
            .compareTo(tester.getCenter(find.text(b)).dx),
      );
      return labels;
    }

    testWidgets('long-press drag changes what the robot runs', (tester) async {
      final robot = _FakeRobot();
      await tester.pumpWidget(app(robot));
      expect(order(tester), ['前进', '转弯', '挥手']);

      final slot =
          tester.getCenter(find.text('转弯')).dx -
          tester.getCenter(find.text('前进')).dx;
      await longPressDrag(tester, '挥手', Offset(-slot * 2, 0));
      expect(order(tester), ['挥手', '前进', '转弯']);

      await tester.tap(find.text('运行'));
      await tester.pump(poll * 2);
      expect(robot.sent, ['wave']);
      robot.current = 'stop';
      await tester.pump(poll * 2);
      expect(robot.sent, ['wave', 'forward']);

      await tester.tap(find.text('停止'));
      await tester.pump();
      expect(robot.sent.last, 'stop');
      expect(find.text('运行'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('a quick drag does not move a block', (tester) async {
      await tester.pumpWidget(app(_FakeRobot()));
      await tester.drag(find.text('挥手'), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(order(tester), ['前进', '转弯', '挥手']);
    });

    testWidgets('blocks stay put while running', (tester) async {
      final robot = _FakeRobot();
      await tester.pumpWidget(app(robot));
      await tester.tap(find.text('运行'));
      await tester.pump(poll);
      await longPressDrag(tester, '挥手', const Offset(-200, 0));
      expect(order(tester), ['前进', '转弯', '挥手']);
      await tester.tap(find.text('停止'));
      await tester.pumpAndSettle();
    });

    testWidgets('leaving the page stops the robot', (tester) async {
      final robot = _FakeRobot();
      await tester.pumpWidget(app(robot));
      await tester.tap(find.text('运行'));
      await tester.pump(poll);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(poll);
      expect(robot.sent, ['forward', 'stop']);
    });

    testWidgets('asks to connect first', (tester) async {
      await tester.pumpWidget(app(BleRobotController()));
      await tester.tap(find.text('运行'));
      await tester.pump();
      expect(find.text(connectFirst), findsOneWidget);
      await tester.pumpAndSettle();
    });
  });
}
