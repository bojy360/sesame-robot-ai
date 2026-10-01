import 'package:flutter_sesame/camera/camera_stream_page.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final t0 = DateTime(2026, 10, 1, 12);

  test('a stream that stops sending frames is stalled', () {
    final recovery = StreamRecovery()..connecting();
    // Still connecting: no frame yet is not a stall.
    expect(recovery.isStalled(t0.add(const Duration(minutes: 1))), isFalse);
    recovery.onFrame(t0);
    expect(recovery.isStalled(t0.add(const Duration(seconds: 2))), isFalse);
    expect(recovery.isStalled(t0.add(const Duration(seconds: 4))), isTrue);
    // Reconnecting waits for the new connection's first frame again.
    recovery.connecting();
    expect(recovery.isStalled(t0.add(const Duration(seconds: 10))), isFalse);
  });

  test('retries only a stream that worked, a bounded number of times', () {
    final never = StreamRecovery()..connecting();
    expect(never.shouldRetry(), isFalse, reason: 'never streamed: show error');

    final recovery = StreamRecovery()..onFrame(t0);
    for (var i = 0; i < StreamRecovery.maxRetries; i++) {
      expect(recovery.shouldRetry(), isTrue);
    }
    expect(recovery.shouldRetry(), isFalse, reason: 'gives up eventually');
    // A frame after reconnecting resets the budget.
    recovery.onFrame(t0.add(const Duration(seconds: 30)));
    expect(recovery.shouldRetry(), isTrue);
  });
}
