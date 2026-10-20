import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_sesame/brain/doodle.dart';
import 'package:flutter_sesame/brain/doodle_artist.dart';
import 'package:flutter_sesame/brain/mind_state.dart';
import 'package:flutter_sesame/cloud/deepseek.dart';
import 'package:flutter_sesame/sketch/doodle_bubble.dart';
import 'package:flutter_sesame/sketch/pixel_preview.dart';
import 'package:flutter_sesame/sketch/pixel_sketch.dart';
import 'package:flutter_sesame/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';

/// Replays a canned reply in arbitrary chunks.
class _FakeDeepSeek extends DeepSeekService {
  _FakeDeepSeek(this.chunks);

  final List<DeepSeekEvent> chunks;

  @override
  Stream<DeepSeekEvent> stream({
    required String apiKey,
    required List<Map<String, Object>> messages,
    List<Map<String, Object>> tools = const [],
    bool thinking = false,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) => Stream.fromIterable(chunks);
}

int cell(int x, int y) => y * 16 + x;

/// Replies with whatever [reply] returns, and remembers the cancel token.
class _StubDeepSeek extends DeepSeekService {
  _StubDeepSeek(this.reply);

  final Stream<DeepSeekEvent> Function() reply;
  CancelToken? cancelToken;

  @override
  Stream<DeepSeekEvent> stream({
    required String apiKey,
    required List<Map<String, Object>> messages,
    List<Map<String, Object>> tools = const [],
    bool thinking = false,
    double? temperature,
    int? maxTokens,
    CancelToken? cancelToken,
  }) {
    this.cancelToken = cancelToken;
    return reply();
  }
}

/// A reply that never sends anything and never ends, like a stalled
/// connection after the response headers.
Stream<DeepSeekEvent> _stalled() => StreamController<DeepSeekEvent>().stream;

void main() {
  group('shapes', () {
    test('line walks from start to end', () {
      expect(rasterizeShape(['line', 0, 0, 3, 0]), [
        cell(0, 0),
        cell(1, 0),
        cell(2, 0),
        cell(3, 0),
      ]);
      expect(rasterizeShape(['line', 2, 2, 0, 0]).first, cell(2, 2));
    });

    test('rect, dots and circles clip to the canvas', () {
      expect(rasterizeShape(['rect', 14, 14, 5, 5]), hasLength(4));
      expect(rasterizeShape(['dot', 1, 1, 20, 20, 2, 2]), [
        cell(1, 1),
        cell(2, 2),
      ]);
      final disc = rasterizeShape(['circle', 8, 8, 3]);
      final ring = rasterizeShape(['ring', 8, 8, 3]);
      expect(disc, contains(cell(8, 8)));
      expect(ring, isNot(contains(cell(8, 8))));
      expect(ring.length, lessThan(disc.length));
      expect(ring, contains(cell(11, 8)));
    });

    test('malformed shapes draw nothing', () {
      expect(rasterizeShape(['line', 0, 0]), isEmpty);
      expect(rasterizeShape(['blob', 1, 2, 3]), isEmpty);
      expect(rasterizeShape(['dot', 'x', 1]), isEmpty);
      expect(rasterizeShape('dot'), isEmpty);
    });
  });

  test('reply lines parse into a header and strokes', () {
    final symbols = {'.', 'R', 'Y'};
    final header = DoodleLine.parse(
      '{"title":"爱心","intent":"想你","caption":"我想你啦"}',
      symbols,
    );
    expect(header, isA<DoodleHeader>());
    expect((header! as DoodleHeader).caption, '我想你啦');
    final stroke = DoodleLine.parse(
      '{"say":"画左半边","color":"R","shapes":[["dot",1,1],["dot",1,1,2,1]]}',
      symbols,
    );
    expect((stroke! as DoodleStrokeLine).stroke.cells, [
      cell(1, 1),
      cell(2, 1),
    ]);
    expect(DoodleLine.parse('```json', symbols), isNull);
    expect(DoodleLine.parse('{"color":"Q","shapes":[]}', symbols), isNull);
    expect(DoodleLine.parse('{"color":"R",', symbols), isNull);
  });

  test('doodle survives JSON and paints its strokes in order', () {
    final doodle = Doodle(
      time: DateTime(2026, 10, 11, 12),
      title: '苹果',
      intent: '想吃东西',
      caption: '我想吃苹果',
      strokes: [
        DoodleStroke(say: '果子', symbol: 'R', cells: [cell(0, 0), cell(1, 0)]),
        DoodleStroke(say: '擦掉', symbol: '.', cells: [cell(1, 0)]),
      ],
    );
    final back = Doodle.fromJson(doodle.toJson())!;
    expect(back.title, '苹果');
    expect(back.strokes, hasLength(2));
    expect(back.rows.first, 'R${'.' * 15}');
    expect(Doodle.fromJson({'time': 1}), isNull);

    final sketch = PixelSketch()..load(back.rows);
    expect(sketch.toGrid(), back.rows.join('\n'));
  });

  test('artist paints streamed strokes, even split across chunks', () async {
    final artist = DoodleArtist(
      pace: 0,
      service: _FakeDeepSeek(const [
        DeepSeekReasoning('想画一颗心'),
        DeepSeekText('{"title":"爱心","intent":"想你",'),
        DeepSeekText('"caption":"想你啦"}\n{"say":"左边","color":"R",'),
        DeepSeekText('"shapes":[["rect",2,2,2,2]]}\n```\n'),
        DeepSeekText('{"say":"右边","color":"R","shapes":[["dot",9,9]]}'),
      ]),
    );
    final phases = <DoodlePhase>{};
    artist.addListener(() => phases.add(artist.phase));
    final doodle = await artist.draw(apiKey: 'k', context: '想主人');
    expect(doodle.title, '爱心');
    expect(doodle.caption, '想你啦');
    expect(doodle.strokes.map((s) => s.say), ['左边', '右边']);
    expect(artist.rows, doodle.rows);
    expect(doodle.rows[2], '..RR............');
    expect(phases, containsAll(DoodlePhase.values));
    expect(artist.busy, isFalse);
  });

  test('artist fails when nothing was drawn', () async {
    final artist = DoodleArtist(
      pace: 0,
      service: _FakeDeepSeek(const [DeepSeekText('我不想画')]),
    );
    await expectLater(
      artist.draw(apiKey: 'k', context: ''),
      throwsA(isA<FormatException>()),
    );
    expect(artist.busy, isFalse);
  });

  group('artist always ends', () {
    test('when DeepSeek goes quiet', () async {
      final service = _StubDeepSeek(_stalled);
      final artist = DoodleArtist(
        pace: 0,
        service: service,
        idleTimeout: const Duration(milliseconds: 50),
      );
      await expectLater(
        artist.draw(apiKey: 'k', context: ''),
        throwsA(
          isA<TimeoutException>().having(
            (e) => e.message,
            'message',
            'DeepSeek 没回应',
          ),
        ),
      );
      expect(artist.busy, isFalse);
      expect(service.cancelToken!.isCancelled, isTrue);
    });

    test('when thinking never stops', () async {
      final artist = DoodleArtist(
        pace: 0,
        service: _StubDeepSeek(
          () => Stream.periodic(
            const Duration(milliseconds: 5),
            (_) => const DeepSeekReasoning('嗯'),
          ),
        ),
        timeLimit: const Duration(milliseconds: 80),
      );
      await expectLater(
        artist.draw(apiKey: 'k', context: ''),
        throwsA(
          isA<TimeoutException>().having((e) => e.message, 'message', '画太久了'),
        ),
      );
      expect(artist.busy, isFalse);
    });

    test('when the request fails', () async {
      final artist = DoodleArtist(
        pace: 0,
        service: _StubDeepSeek(
          () => Stream.error(
            DioException.connectionError(
              requestOptions: RequestOptions(),
              reason: 'offline',
            ),
          ),
        ),
      );
      await expectLater(
        artist.draw(apiKey: 'k', context: ''),
        throwsA(isA<DioException>()),
      );
      expect(artist.busy, isFalse);
    });

    test('when stopped, and can draw again', () async {
      var stall = true;
      final service = _StubDeepSeek(
        () => stall
            ? _stalled()
            : Stream.value(
                const DeepSeekText('{"color":"R","shapes":[["dot",1,1]]}'),
              ),
      );
      final artist = DoodleArtist(pace: 0, service: service);
      final drawing = artist.draw(apiKey: 'k', context: '');
      expect(artist.phase, DoodlePhase.planning);
      artist.stop();
      await expectLater(
        drawing,
        throwsA(isA<StateError>().having((e) => e.message, 'message', '已停止')),
      );
      expect(artist.busy, isFalse);
      expect(service.cancelToken!.isCancelled, isTrue);

      stall = false;
      final doodle = await artist.draw(apiKey: 'k', context: '');
      expect(doodle.rows[1], '.R..............');
    });
  });

  test('motive follows the drives', () {
    final calm = MindState()
      ..social = 0.2
      ..energy = 0.9
      ..valence = 0;
    expect(pickDoodleMotive(calm, DateTime(2026, 10, 11, 15)), isNull);
    expect(
      pickDoodleMotive(calm, DateTime(2026, 10, 11, 12)),
      DoodleMotive.hungry,
    );
    final lonely = MindState()
      ..social = 0.9
      ..energy = 0.9
      ..valence = 0;
    expect(
      pickDoodleMotive(
        lonely,
        DateTime(2026, 10, 11, 15),
        random: math.Random(1),
      ),
      DoodleMotive.miss,
    );
  });

  testWidgets('bubble shows the picture and its words, and opens it', (
    tester,
  ) async {
    var opened = 0;
    var closed = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: DoodleBubble(
            doodle: Doodle(
              time: DateTime.now(),
              title: '爱心',
              intent: '想你',
              caption: '主人快回来',
              strokes: [
                DoodleStroke(say: '心', symbol: 'R', cells: [cell(3, 3)]),
              ],
            ),
            artist: DoodleArtist(pace: 0),
            onTap: () => opened++,
            onClose: () => closed++,
          ),
        ),
      ),
    );
    expect(find.text('主人快回来'), findsOneWidget);
    // The bubble is as wide as the picture plus padding, whatever the
    // words, so it never changes size.
    final bubble = find
        .ancestor(of: find.text('主人快回来'), matching: find.byType(Material))
        .first;
    final picture = find.byType(PixelPreview);
    expect(
      tester.getSize(bubble).width,
      tester.getSize(picture).width + 2 * Spacing.sm,
    );
    expect(find.textContaining('想你'), findsOneWidget);
    await tester.tap(find.text('主人快回来'));
    expect(opened, 1);
    await tester.tap(find.byTooltip('关闭'));
    expect(closed, 1);
    expect(opened, 1);
  });

  testWidgets('bubble stops a drawing in progress', (tester) async {
    final artist = DoodleArtist(pace: 0, service: _StubDeepSeek(_stalled));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: Scaffold(
          body: DoodleBubble(
            doodle: null,
            artist: artist,
            onTap: () {},
            onClose: () {},
          ),
        ),
      ),
    );
    Object? failure;
    unawaited(
      artist.draw(apiKey: 'k', context: '').catchError((Object e) {
        failure = e;
        return Doodle(
          time: DateTime.now(),
          title: '',
          intent: '',
          caption: '',
          strokes: const [],
        );
      }),
    );
    await tester.pump();
    expect(find.text('构思中…'), findsOneWidget);
    expect(find.byTooltip('关闭'), findsNothing);
    await tester.tap(find.byTooltip('停止'));
    await tester.pump();
    expect(failure, isA<StateError>());
    expect(artist.busy, isFalse);
    expect(find.byType(PixelPreview), findsNothing);
  });
}
