import 'dart:async';

import 'package:flutter/foundation.dart';

import 'wechat_notice.dart';

/// Shows a notice bitmap on the robot, optionally with a motion.
typedef NoticeSender =
    Future<void> Function(Uint8List bitmap, {String? command});

/// Sends WeChat messages to the robot's screen, waving for the first one.
///
/// Every message updates the screen, but the robot only waves when a
/// message follows [quietPeriod] without messages, so a busy chat waves
/// once at its start instead of for each message. Messages that arrive
/// while one is being sent are coalesced (only the newest is sent), and
/// WeChat re-posting the same notification within [duplicateWindow] is
/// ignored.
class NoticeForwarder {
  NoticeForwarder({
    required this.canSend,
    required this.send,
    this.motion = 'wave',
    this.quietPeriod = const Duration(seconds: 30),
    this.duplicateWindow = const Duration(seconds: 5),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final bool Function() canSend;
  final NoticeSender send;
  final String motion;
  final Duration quietPeriod;
  final Duration duplicateWindow;
  final DateTime Function() _clock;

  StreamSubscription<WechatNotice>? _subscription;
  WechatNotice? _pending;
  bool _pendingMove = false;
  bool _sending = false;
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
    if (lastSeen == null || now.difference(lastSeen) >= quietPeriod) {
      _pendingMove = true;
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
        final move = _pendingMove;
        _pending = null;
        _pendingMove = false;
        if (!canSend()) {
          debugPrint(
            'WeChat notice skipped: robot not connected or lacks notice',
          );
          continue;
        }
        try {
          await send(notice.bitmap, command: move ? motion : null);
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
    _pendingMove = false;
  }
}
