import 'package:flutter/material.dart';
import 'package:flutter_sesame/camera/camera_activity.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the camera is in use while any user reports it', () {
    final activity = CameraActivity.shared;
    final stream = Object();
    final eyes = Object();
    activity.report(stream, true);
    activity.report(eyes, true);
    expect(activity.value, isTrue);
    activity.report(stream, false);
    expect(activity.value, isTrue, reason: 'the eyes still use it');
    activity.report(stream, false);
    activity.report(eyes, false);
    expect(activity.value, isFalse);
  });

  testWidgets('the icon blinks a red dot in its middle while in use', (
    tester,
  ) async {
    final activity = ValueNotifier(false);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(child: CameraLiveIcon(activity: activity)),
      ),
    );
    final dot = find.byKey(const Key('camera-live-dot'));
    expect(dot, findsNothing);
    expect(tester.hasRunningAnimations, isFalse);

    activity.value = true;
    await tester.pump();
    expect(dot, findsOneWidget);
    final icon = tester.getRect(find.byIcon(Icons.videocam_outlined));
    expect(icon.contains(tester.getCenter(dot)), isTrue);
    expect(icon.size, const Size.square(24), reason: 'the dot keeps the size');
    double opacity() => tester
        .widget<FadeTransition>(
          find.ancestor(of: dot, matching: find.byType(FadeTransition)).first,
        )
        .opacity
        .value;
    final bright = opacity();
    await tester.pump(const Duration(milliseconds: 700));
    expect(opacity(), lessThan(bright), reason: 'it blinks');

    activity.value = false;
    await tester.pump();
    expect(dot, findsNothing);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
