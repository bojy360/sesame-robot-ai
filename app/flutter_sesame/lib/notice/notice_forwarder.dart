import 'dart:async';

import 'package:flutter/foundation.dart';

import 'wechat_notice.dart';

/// Shows a notice bitmap on the robot, optionally with a motion.
typedef NoticeSender =
    Future<void> Function(Uint8List bitmap, {String? command});

/// Sends WeChat messages to the robot's screen with a short shake.
///
/// Messages that arrive while one is being sent are coalesced: only the
/// newest is sent next. WeChat re-posting the same notification within
/// [duplicateWindow] is ignored, and the robot shakes at most once per
/// [motionCooldown] so a busy chat does not keep it moving.
class NoticeForwarder {
  NoticeForwarder({
    required this.canSend,
    required this.send,
    this.motion = 'shake',
    this.motionCooldown = const Duration(seconds: 20),
    this.duplicateWindow = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final bool Function() canSend;
  final NoticeSender send;
  final String motion;
  final Duration motionCooldown;
  final Duration duplicateWindow;
  final DateTime Function() _clock;

  StreamSubscription<WechatNotice>? _subscription;
  WechatNotice? _pending;
  bool _sending = false;
  DateTime? _lastMotion;
  String? _lastKey;
  DateTime? _lastSeen;

  void listen(Stream<WechatNotice> notices) {
    _subscription?.cancel();
    _subscription = notices.listen(
      add,
      onError: (Object error) => debugPrint('WeChat notices: $error'),
    );
  }

  void add(WechatNotice notice) {
    final now = _clock();
    final key = '${notice.title}\n${notice.text}';
    final lastSeen = _lastSeen;
    if (key == _lastKey &&
        lastSeen != null &&
        now.difference(lastSeen) < duplicateWindow) {
      return;
    }
    _lastKey = key;
    _lastSeen = now;
    _pending = notice;
    unawaited(_pump());
  }

  /// Whether nothing is pending or being sent.
  bool get idle => !_sending && _pending == null;

  Future<void> _pump() async {
    if (_sending) return;
    _sending = true;
    try {
      while (_pending != null) {
        final notice = _pending!;
        _pending = null;
        if (!canSend()) continue;
        final now = _clock();
        final lastMotion = _lastMotion;
        final move =
            lastMotion == null || now.difference(lastMotion) >= motionCooldown;
        try {
          await send(notice.bitmap, command: move ? motion : null);
          if (move) _lastMotion = now;
        } catch (error) {
          debugPrint('WeChat notice not shown: $error');
        }
      }
    } finally {
      _sending = false;
    }
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
    _pending = null;
  }
}
