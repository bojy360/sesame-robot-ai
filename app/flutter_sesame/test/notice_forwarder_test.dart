import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_sesame/notice/notice_forwarder.dart';
import 'package:flutter_sesame/notice/wechat_notice.dart';
import 'package:flutter_test/flutter_test.dart';

WechatNotice _notice(String text, [int marker = 0]) => WechatNotice(
  title: '张三',
  text: text,
  time: DateTime(2026),
  bitmap: Uint8List(1024)..[0] = marker,
);

void main() {
  late DateTime now;
  late List<(int, String?)> sent;
  late bool connected;
  Completer<void>? gate;

  NoticeForwarder forwarder() => NoticeForwarder(
    canSend: () => connected,
    send: (bitmap, {command}) async {
      sent.add((bitmap[0], command));
      await gate?.future;
    },
    clock: () => now,
  );

  setUp(() {
    now = DateTime(2026, 9, 28, 12);
    sent = [];
    connected = true;
    gate = null;
  });

  test('shakes once per cooldown and ignores re-posted duplicates', () async {
    final notices = forwarder();
    notices.add(_notice('你好', 1));
    await pumpEventQueue();
    notices.add(_notice('你好', 2));
    now = now.add(const Duration(seconds: 3));
    notices.add(_notice('在吗', 3));
    await pumpEventQueue();
    now = now.add(const Duration(seconds: 20));
    notices.add(_notice('在吗？', 4));
    await pumpEventQueue();
    expect(sent, [(1, 'shake'), (3, null), (4, 'shake')]);
  });

  test('coalesces messages that arrive while sending', () async {
    final notices = forwarder();
    gate = Completer<void>();
    notices.add(_notice('一', 1));
    await pumpEventQueue();
    notices.add(_notice('二', 2));
    notices.add(_notice('三', 3));
    expect(notices.idle, isFalse);
    gate!.complete();
    await pumpEventQueue();
    expect(sent.map((s) => s.$1), [1, 3]);
    expect(notices.idle, isTrue);
  });

  test('drops messages while the robot is not connected', () async {
    final notices = forwarder();
    connected = false;
    notices.add(_notice('你好'));
    await pumpEventQueue();
    expect(sent, isEmpty);
  });
}
