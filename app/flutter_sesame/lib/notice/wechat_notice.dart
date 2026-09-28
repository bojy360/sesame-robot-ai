import 'dart:io';

import 'package:flutter/services.dart';

/// A WeChat message read from the phone's notifications (Android only),
/// with its rendering for the robot's 128x64 OLED.
class WechatNotice {
  const WechatNotice({
    required this.title,
    required this.text,
    required this.time,
    required this.bitmap,
  });

  factory WechatNotice.fromMap(Map<Object?, Object?> map) => WechatNotice(
    title: map['title'] as String? ?? '',
    text: map['text'] as String? ?? '',
    time: DateTime.fromMillisecondsSinceEpoch(map['time'] as int? ?? 0),
    bitmap: map['bitmap'] as Uint8List,
  );

  /// Chat name (the sender, or the group).
  final String title;
  final String text;
  final DateTime time;

  /// image2cpp layout: row-major, MSB first, 1 = lit.
  final Uint8List bitmap;
}

/// Platform side of WeChat reminders (android/.../NoticeChannel.kt): the
/// notification-access setting and the stream of messages.
class WechatNoticeSource {
  WechatNoticeSource._();

  static const _methods = MethodChannel('sesame/notice');
  static const _events = EventChannel('sesame/notice/events');

  /// Reading other apps' notifications is only possible on Android.
  static bool get supported => Platform.isAndroid;

  static Future<bool> accessGranted() async =>
      await _methods.invokeMethod<bool>('isAccessGranted') ?? false;

  /// Opens the system page where the user grants notification access.
  static Future<void> openAccessSettings() =>
      _methods.invokeMethod<void>('openAccessSettings');

  static Stream<WechatNotice> notices() => _events.receiveBroadcastStream().map(
    (event) => WechatNotice.fromMap(event as Map<Object?, Object?>),
  );
}
