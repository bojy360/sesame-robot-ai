import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../brain/doodle.dart';
import '../brain/local_model.dart';
import '../chat/chat_view.dart' show formatSeconds;
import '../cloud/deepseek.dart';
import '../cloud/key_dialog.dart';
import '../ui/ui.dart';
import 'pixel_sketch.dart';
import 'sketch_reader.dart';

/// 画板 tab: draw 16×16 pixel art and ask the on-device model or DeepSeek
/// what it is.
class SketchPage extends StatefulWidget {
  const SketchPage({super.key, this.sketch, this.doodle});

  /// The drawing, when the app shell owns it (to load the robot's
  /// pictures into it); otherwise the page makes its own.
  final PixelSketch? sketch;

  /// The robot's picture to show: replayed onto the canvas stroke by
  /// stroke, with its words above it.
  final ValueNotifier<Doodle?>? doodle;

  @override
  State<SketchPage> createState() => _SketchPageState();
}

class _SketchPageState extends State<SketchPage> {
  late final _sketch = widget.sketch ?? PixelSketch();
  final _reader = SketchReader();

  /// Selected [pixelPalette] index; null is the eraser.
  int? _color = 0;

  /// Bumped to stop a running replay.
  int _replayRun = 0;

  /// What the robot said for the stroke being replayed.
  String? _replaySay;

  @override
  void initState() {
    super.initState();
    widget.doodle?.addListener(_onDoodle);
    _onDoodle();
  }

  void _onDoodle() {
    if (widget.doodle?.value case final doodle?) unawaited(_replay(doodle));
  }

  /// Redraws [doodle] the way the robot drew it, a bit faster. The canvas
  /// is cleared first (undoable); touching the canvas stops the replay.
  Future<void> _replay(Doodle doodle) async {
    final run = ++_replayRun;
    bool live() => run == _replayRun && mounted;
    _sketch.load(const []);
    for (final stroke in doodle.strokes) {
      if (!live()) return;
      setState(() => _replaySay = stroke.say);
      final perPixel = (700 / stroke.cells.length).clamp(12, 60).round();
      for (final cell in stroke.cells) {
        if (!live()) return;
        _sketch.paintCell(cell, stroke.symbol);
        await Future<void>.delayed(Duration(milliseconds: perPixel));
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (live()) setState(() => _replaySay = null);
  }

  void _stopReplay() {
    if (_replaySay == null) return;
    _replayRun++;
    setState(() => _replaySay = null);
  }

  @override
  void dispose() {
    _replayRun++;
    widget.doodle?.removeListener(_onDoodle);
    _reader.dispose();
    if (widget.sketch == null) _sketch.dispose();
    super.dispose();
  }

  Future<void> _read() async {
    if (_sketch.isEmpty) {
      showToast(context, '先画点什么');
      return;
    }
    if (_reader.engine == SketchEngine.deepSeek) {
      final keys = DeepSeekKeyStore();
      var apiKey = await keys.read();
      if (apiKey == null) {
        if (!mounted) return;
        final entered = (await showDeepSeekKeyDialog(context))?.trim();
        if (entered == null || entered.isEmpty) return;
        await keys.save(entered);
        apiKey = entered;
      }
      await _reader.read(_sketch.toPrompt(), apiKey: apiKey);
      return;
    }
    if (!_reader.model.isReady && !await _reader.model.isDownloaded()) {
      if (!mounted) return;
      final ok = await confirmAction(
        context,
        title: '下载模型',
        message: '$modelDisplayName，约 ${modelSizeBytes ~/ 1024 ~/ 1024} MB',
        confirm: '下载',
      );
      if (!ok) return;
    }
    await _reader.read(_sketch.toPrompt());
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('画板'),
      actions: [
        ListenableBuilder(
          listenable: _sketch,
          builder: (context, _) => Row(
            children: [
              IconButton(
                tooltip: '撤销',
                icon: const Icon(Icons.undo),
                onPressed: _sketch.canUndo
                    ? () {
                        _stopReplay();
                        _sketch.undo();
                      }
                    : null,
              ),
              IconButton(
                tooltip: '清空',
                icon: const Icon(Icons.delete_outline),
                onPressed: _sketch.isEmpty
                    ? null
                    : () {
                        _stopReplay();
                        _sketch.clear();
                      },
              ),
            ],
          ),
        ),
      ],
    ),
    body: ListView(
      padding: const EdgeInsets.all(Spacing.lg),
      children: [
        if (widget.doodle case final doodle?)
          ValueListenableBuilder(
            valueListenable: doodle,
            builder: (context, value, _) => value == null
                ? const SizedBox.shrink()
                : _DoodleNote(
                    doodle: value,
                    say: _replaySay,
                    onReplay: () => _replay(value),
                    onClose: () {
                      _stopReplay();
                      doodle.value = null;
                    },
                  ),
          ),
        Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: _PixelCanvas(
              sketch: _sketch,
              color: () => _color,
              onTouch: _stopReplay,
            ),
          ),
        ),
        const SizedBox(height: Spacing.md),
        _Palette(
          selected: _color,
          onSelected: (color) => setState(() => _color = color),
        ),
        const SizedBox(height: Spacing.lg),
        ListenableBuilder(
          listenable: _reader,
          builder: (context, _) => _ResultCard(reader: _reader, onRead: _read),
        ),
      ],
    ),
  );
}

/// What the robot drew and said, above the canvas; while replaying, the
/// words of the stroke being drawn.
class _DoodleNote extends StatelessWidget {
  const _DoodleNote({
    required this.doodle,
    required this.say,
    required this.onReplay,
    required this.onClose,
  });

  final Doodle doodle;
  final String? say;
  final VoidCallback onReplay;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = doodle.title.isEmpty ? '小蛛的画' : '小蛛画的${doodle.title}';
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.sm),
      child: Row(
        children: [
          Icon(Icons.brush_rounded, size: 18, color: theme.colorScheme.primary),
          const SizedBox(width: Spacing.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  doodle.caption.isEmpty ? title : '$title：${doodle.caption}',
                  style: theme.textTheme.bodyMedium,
                ),
                if (say != null && say!.isNotEmpty)
                  Text('$say…', style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          IconButton(
            tooltip: '重播',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.replay, size: 18),
            onPressed: onReplay,
          ),
          IconButton(
            tooltip: '关闭',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.close, size: 18),
            onPressed: onClose,
          ),
        ],
      ),
    );
  }
}

/// The 16×16 grid. Tap or drag to paint with the current colour.
///
/// The canvas claims the pointer as soon as it touches down
/// ([EagerGestureRecognizer]), so dragging on it paints instead of
/// scrolling the page; positions come from the raw pointer events.
class _PixelCanvas extends StatefulWidget {
  const _PixelCanvas({
    required this.sketch,
    required this.color,
    required this.onTouch,
  });

  final PixelSketch sketch;
  final int? Function() color;

  /// Called as a stroke starts (stops a replay).
  final VoidCallback onTouch;

  @override
  State<_PixelCanvas> createState() => _PixelCanvasState();
}

class _PixelCanvasState extends State<_PixelCanvas> {
  /// The finger that is painting; other fingers are ignored meanwhile.
  int? _pointer;

  void _paintAt(Offset local, double side) {
    final cell = side / PixelSketch.size;
    widget.sketch.paint(
      (local.dx / cell).floor(),
      (local.dy / cell).floor(),
      widget.color(),
    );
  }

  void _up(PointerEvent event) {
    if (event.pointer == _pointer) _pointer = null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final side = constraints.maxWidth;
          return Semantics(
            label: '像素画布',
            child: RawGestureDetector(
              gestures: {
                EagerGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<
                      EagerGestureRecognizer
                    >(EagerGestureRecognizer.new, (_) {}),
              },
              child: Listener(
                onPointerDown: (event) {
                  if (_pointer != null) return;
                  _pointer = event.pointer;
                  widget.onTouch();
                  widget.sketch.beginStroke();
                  _paintAt(event.localPosition, side);
                },
                onPointerMove: (event) {
                  if (event.pointer == _pointer) {
                    _paintAt(event.localPosition, side);
                  }
                },
                onPointerUp: _up,
                onPointerCancel: _up,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.sm),
                  child: CustomPaint(
                    size: Size.square(side),
                    painter: _CanvasPainter(
                      widget.sketch,
                      background: colors.surfaceContainerHighest,
                      grid: colors.outlineVariant,
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter(this.sketch, {required this.background, required this.grid})
    : super(repaint: sketch);

  final PixelSketch sketch;
  final Color background;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / PixelSketch.size;
    canvas.drawRect(Offset.zero & size, Paint()..color = background);
    final fill = Paint();
    for (var y = 0; y < PixelSketch.size; y++) {
      for (var x = 0; x < PixelSketch.size; x++) {
        final c = sketch.at(x, y);
        if (c == null) continue;
        fill.color = pixelPalette[c].color;
        // Slight overlap hides hairline seams between filled cells.
        canvas.drawRect(
          Rect.fromLTWH(x * cell, y * cell, cell + 0.5, cell + 0.5),
          fill,
        );
      }
    }
    final line = Paint()
      ..color = grid
      ..strokeWidth = 0.5;
    for (var i = 1; i < PixelSketch.size; i++) {
      final p = i * cell;
      canvas
        ..drawLine(Offset(p, 0), Offset(p, size.height), line)
        ..drawLine(Offset(0, p), Offset(size.width, p), line);
    }
  }

  @override
  bool shouldRepaint(_CanvasPainter old) =>
      old.sketch != sketch || old.background != background || old.grid != grid;
}

class _Palette extends StatelessWidget {
  const _Palette({required this.selected, required this.onSelected});

  final int? selected;
  final ValueChanged<int?> onSelected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    Widget swatch({
      required int? value,
      required String tooltip,
      Color? fill,
      Widget? child,
    }) {
      final active = selected == value;
      return Tooltip(
        message: tooltip,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: () => onSelected(value),
          child: Container(
            width: 36,
            height: 36,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: fill,
              shape: BoxShape.circle,
              border: Border.all(
                color: active ? colors.primary : colors.outlineVariant,
                width: active ? 3 : 1,
              ),
            ),
            child: child,
          ),
        ),
      );
    }

    return Wrap(
      alignment: WrapAlignment.center,
      spacing: Spacing.sm,
      runSpacing: Spacing.sm,
      children: [
        for (var i = 0; i < pixelPalette.length; i++)
          swatch(
            value: i,
            tooltip: pixelPalette[i].name,
            fill: pixelPalette[i].color,
          ),
        swatch(
          value: null,
          tooltip: '橡皮',
          child: Icon(Icons.auto_fix_normal, size: 18, color: colors.onSurface),
        ),
      ],
    );
  }
}

class _ResultCard extends StatelessWidget {
  const _ResultCard({required this.reader, required this.onRead});

  final SketchReader reader;
  final VoidCallback onRead;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = reader.model;
    final muted = theme.textTheme.bodySmall;
    final local = reader.engine == SketchEngine.local;
    final status = switch (model.status) {
      _ when !reader.busy => null,
      _ when !local => '识别中…',
      ModelStatus.downloading =>
        model.downloadedBytes == 0
            ? '准备中…'
            : '下载 ${model.downloadedBytes ~/ 1024 ~/ 1024} MB…',
      ModelStatus.loading => '加载中…',
      _ => '识别中…',
    };
    final stats = reader.stats;
    return SectionCard(
      title: '识别',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('思考', style: theme.textTheme.bodySmall),
          Switch(
            value: reader.thinking,
            onChanged: reader.busy ? null : reader.setThinking,
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<SketchEngine>(
            segments: const [
              ButtonSegment(
                value: SketchEngine.local,
                icon: Icon(Icons.phone_android),
                label: Text('本地'),
              ),
              ButtonSegment(
                value: SketchEngine.deepSeek,
                icon: Icon(Icons.cloud_outlined),
                label: Text('DeepSeek'),
              ),
            ],
            selected: {reader.engine},
            onSelectionChanged: reader.busy
                ? null
                : (value) => reader.setEngine(value.single),
          ),
          const SizedBox(height: Spacing.md),
          if (status != null) ...[
            Text(status, style: muted),
            const SizedBox(height: Spacing.xs),
            LinearProgressIndicator(
              value: local && model.status == ModelStatus.downloading
                  ? model.downloadProgress
                  : null,
            ),
            const SizedBox(height: Spacing.md),
          ],
          if (reader.error != null) ...[
            Text(
              '识别失败：${reader.error}',
              style: TextStyle(color: theme.colorScheme.error),
            ),
            const SizedBox(height: Spacing.md),
          ],
          if (reader.answer.isNotEmpty) ...[
            SelectableText(reader.answer, style: theme.textTheme.bodyLarge),
            const SizedBox(height: Spacing.sm),
          ],
          if (reader.thought.isNotEmpty)
            Theme(
              data: theme.copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                tilePadding: EdgeInsets.zero,
                childrenPadding: const EdgeInsets.only(bottom: Spacing.sm),
                title: Text('思考过程', style: muted),
                children: [SelectableText(reader.thought, style: muted)],
              ),
            ),
          if (stats != null) ...[
            Text(
              '${stats.promptTokens} → ${stats.completionTokens} tokens · '
              '首字 ${formatSeconds(stats.firstToken)} · '
              '共 ${formatSeconds(stats.total)}',
              style: theme.textTheme.labelSmall,
            ),
            const SizedBox(height: Spacing.md),
          ],
          reader.busy
              ? FilledButton.tonalIcon(
                  onPressed: reader.stop,
                  icon: const Icon(Icons.stop_rounded),
                  label: const Text('停止'),
                )
              : FilledButton.icon(
                  onPressed: onRead,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('识别'),
                ),
        ],
      ),
    );
  }
}
