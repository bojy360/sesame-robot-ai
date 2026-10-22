import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../cloud/deepseek.dart';
import '../sketch/pixel_sketch.dart';
import 'doodle.dart';
import 'persona.dart';

enum DoodlePhase { idle, planning, drawing }

final _symbols = {emptySymbol, for (final c in pixelPalette) c.symbol};

final _systemPrompt =
    '$robotPersona\n'
    '现在你要在一块 16×16 的像素画布上，给主人画一幅画，表达你此刻的心意。'
    '画什么由你自己决定：可以是想念、想吃的东西、心情、刚才的念头、和主人的回忆……\n'
    '先想清楚画什么、怎么构图，然后像人一样一笔一笔地画：先大块和轮廓，再细节，最后点缀。\n'
    '输出严格的 JSON Lines：每行一个 JSON 对象，不要代码块，不要其他文字。\n'
    '第一行：{"title":"画的是什么，8 字内","intent":"想表达的心意，6 字内",'
    '"caption":"画好后对主人说的话，用“我”自称，20 字内"}\n'
    '之后每行一笔：{"say":"这一笔在画什么，10 字内","color":"颜色","shapes":[形状…]}\n'
    '坐标：x 0–15 从左到右，y 0–15 从上到下。\n'
    '颜色：${[for (final c in pixelPalette) '${c.symbol}=${c.name}'].join('，')}，'
    '$emptySymbol=擦掉。画布背景是深灰色，空白处不用画背景。\n'
    '形状：["dot",x,y]（可接多个点：["dot",x1,y1,x2,y2,…]），'
    '["line",x1,y1,x2,y2]，["rect",x,y,宽,高]（实心），'
    '["circle",cx,cy,r]（实心圆），["ring",cx,cy,r]（空心圆）。\n'
    '一共画 5 到 14 笔，画面要饱满、让人一眼看懂。';

/// Draws a picture for the owner with DeepSeek: it decides what to draw
/// (thinking first), then sends the picture stroke by stroke as JSON lines.
/// Each stroke is painted onto [cells] pixel by pixel as it arrives, so
/// the drawing appears gradually instead of all at once.
class DoodleArtist extends ChangeNotifier {
  DoodleArtist({
    DeepSeekService? service,
    this.pace = 1,
    this.idleTimeout = const Duration(seconds: 45),
    this.timeLimit = const Duration(minutes: 3),
  }) : _service = service ?? DeepSeekService();

  final DeepSeekService _service;

  /// Scales the drawing speed's delays (0 in tests).
  final double pace;

  /// Gives up when DeepSeek sends nothing (not even reasoning) this long.
  final Duration idleTimeout;

  /// Gives up when the reply has not finished this long after asking.
  final Duration timeLimit;

  DoodlePhase phase = DoodlePhase.idle;

  /// The canvas being drawn, `y * 16 + x` → symbol.
  final cells = List.filled(doodleSize * doodleSize, emptySymbol);

  /// What the robot is doing right now ("构思中…", or a stroke's words).
  String say = '';
  String title = '';

  bool get busy => phase != DoodlePhase.idle;

  CancelToken? _cancel;
  void Function([Object? error])? _end;
  bool _cancelled = false;

  /// The canvas as 16 rows.
  List<String> get rows => [
    for (var y = 0; y < doodleSize; y++)
      cells.sublist(y * doodleSize, (y + 1) * doodleSize).join(),
  ];

  /// Draws one picture. [context] describes the robot's state for the
  /// prompt. Always ends: throws when the request fails, times out
  /// ([TimeoutException]), is [stop]ped (`StateError('已停止')`) or
  /// nothing was drawn.
  Future<Doodle> draw({required String apiKey, required String context}) async {
    if (busy) throw StateError('正在画画');
    final time = DateTime.now();
    cells.fillRange(0, cells.length, emptySymbol);
    _cancelled = false;
    phase = DoodlePhase.planning;
    say = '构思中…';
    title = '';
    notifyListeners();

    DoodleHeader? header;
    final strokes = <DoodleStroke>[];
    final pending = <DoodleStroke>[];
    var streamDone = false;
    Completer<void>? wake;
    void poke() {
      if (wake case final w? when !w.isCompleted) w.complete();
    }

    // Paints queued strokes at a hand-drawing pace while more arrive.
    Future<void> painter() async {
      while (!_cancelled) {
        if (pending.isEmpty) {
          if (streamDone) return;
          wake = Completer();
          await wake!.future;
          continue;
        }
        final stroke = pending.removeAt(0);
        phase = DoodlePhase.drawing;
        if (stroke.say.isNotEmpty) say = stroke.say;
        notifyListeners();
        // Long fills go faster per pixel so each stroke takes ~0.4–2 s.
        final perPixel = (1600 / stroke.cells.length).clamp(25, 110);
        for (final c in stroke.cells) {
          if (_cancelled) return;
          cells[c] = stroke.symbol;
          notifyListeners();
          await _pause(perPixel);
        }
        await _pause(350);
      }
    }

    final painting = painter();
    final cancel = _cancel = CancelToken();
    // Ends the request: the stream finished, failed, timed out or was
    // stopped. Completed only once; the first reason wins.
    final finished = Completer<void>();
    void end([Object? error]) {
      if (finished.isCompleted) return;
      if (error == null) {
        finished.complete();
      } else {
        finished.completeError(error);
      }
    }

    _end = end;
    final buffer = StringBuffer();
    var thought = 0;
    void take(String line) {
      switch (DoodleLine.parse(line, _symbols)) {
        case final DoodleHeader h:
          header ??= h;
          title = h.title;
          notifyListeners();
        case DoodleStrokeLine(:final stroke):
          strokes.add(stroke);
          pending.add(stroke);
          poke();
        case null:
          break;
      }
    }

    // Dio's receiveTimeout only covers the response headers, so a stalled
    // SSE body would hang forever: this watchdog does not depend on it.
    final deadline = Timer(timeLimit, () => end(TimeoutException('画太久了')));
    final subscription = _service
        .stream(
          apiKey: apiKey,
          messages: [
            {'role': 'system', 'content': _systemPrompt},
            {'role': 'user', 'content': context},
          ],
          thinking: true,
          cancelToken: cancel,
        )
        .timeout(
          idleTimeout,
          onTimeout: (sink) => end(TimeoutException('DeepSeek 没回应')),
        )
        .listen(
          (event) {
            // Before the first stroke, show that the request is alive.
            if (strokes.isEmpty && header == null) {
              switch (event) {
                case DeepSeekProgress(stage: DeepSeekStage.queued):
                  say = 'DeepSeek 排队中…';
                  notifyListeners();
                case DeepSeekReasoning(:final text):
                  thought += text.length;
                  say = '构思中…\n已想 $thought 字';
                  notifyListeners();
                default:
              }
            }
            if (event is! DeepSeekText) return;
            buffer.write(event.text);
            final text = buffer.toString();
            final cut = text.lastIndexOf('\n');
            if (cut < 0) return;
            buffer
              ..clear()
              ..write(text.substring(cut + 1));
            text.substring(0, cut).split('\n').forEach(take);
          },
          onError: end,
          onDone: end,
          cancelOnError: true,
        );
    try {
      await finished.future;
      take(buffer.toString());
    } finally {
      deadline.cancel();
      // Not awaited: a generator stuck on a dead socket may never finish
      // cancelling; the cancel token closes the connection.
      unawaited(subscription.cancel());
      if (!cancel.isCancelled) cancel.cancel();
      if (identical(_end, end)) _end = null;
      streamDone = true;
      poke();
      await painting;
      if (identical(_cancel, cancel)) _cancel = null;
      phase = DoodlePhase.idle;
      notifyListeners();
    }
    if (_cancelled) throw StateError('已停止');
    if (strokes.isEmpty) throw const FormatException('没画出东西');
    return Doodle(
      time: time,
      title: header?.title ?? '',
      intent: header?.intent ?? '',
      caption: header?.caption ?? '',
      strokes: strokes,
    );
  }

  Future<void> _pause(num ms) => pace <= 0
      ? Future.value()
      : Future.delayed(Duration(milliseconds: (ms * pace).round()));

  void stop() {
    if (!busy) return;
    _cancelled = true;
    _end?.call(StateError('已停止'));
    _cancel?.cancel();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
