import 'package:flutter/material.dart';

import '../brain/doodle.dart';
import '../robot_model_view.dart';
import '../robot_pose.dart';
import '../sketch/pixel_preview.dart';
import '../sketch/pixel_sketch.dart';
import '../ui/ui.dart';
import 'cart_page.dart';
import 'decal.dart';
import 'paint_cart.dart';
import 'paint_scheme.dart';

/// Colors a swatch row offers for any part.
const _swatches = <int>[
  0xfff4f4f0, 0xffd3d8dd, 0xff8a9099, 0xff3c424b, 0xff1c1c1e, //
  0xfff28c28, 0xffe53935, 0xffff2e88, 0xffffb3c7, 0xffd4a537,
  0xfffff1a8, 0xff7cb342, 0xff5b6b3a, 0xff00e5ff, 0xff1e88e5,
  0xffa8e6ff, 0xff7e57c2, 0xffc7b8ff,
];

/// Paint job editor: per-part colors, and stickers ([Decal]s) tapped onto
/// the model. Every change is saved and shown on the robot model elsewhere
/// in the App. [sketch] (the 画板 drawing) and [doodle] (the robot's latest
/// picture) are offered as stickers when present.
class PaintPage extends StatefulWidget {
  const PaintPage({
    super.key,
    this.angles = standPose,
    this.sketch,
    this.doodle,
  });

  final Map<String, num> angles;
  final PixelSketch? sketch;
  final Doodle? doodle;

  @override
  State<PaintPage> createState() => _PaintPageState();
}

class _PaintPageState extends State<PaintPage> {
  final _store = PaintStore.shared;
  final _cart = PaintCart.shared;
  late PaintScheme _scheme = _store.value;
  PaintMode _mode = PaintMode.parts;
  PaintPart _part = PaintPart.top;
  int _highlightSerial = 0;

  /// What the next tap on the model sticks.
  Sticker _sticker = Sticker.emoji(emojiStickers.first);
  String? _selected;

  @override
  void initState() {
    super.initState();
    _store.load().then((_) {
      if (mounted) setState(() => _scheme = _store.value);
    });
    _cart.load();
  }

  /// Puts every recolored part in the cart, one line each.
  Future<void> _addToCart() async {
    final items = recoloredParts(_scheme);
    if (items.isEmpty) {
      showToast(context, '没有改色的零件');
      return;
    }
    await _cart.addAll(items);
    if (mounted) showToast(context, '已加入 ${items.length} 种零件');
  }

  void _save(PaintScheme scheme) {
    setState(() => _scheme = scheme);
    _store.save(scheme);
  }

  void _select(PaintPart part, {bool flash = true}) => setState(() {
    _part = part;
    if (flash) _highlightSerial++;
  });

  void _paintPart(PartPaint paint) => _save(_scheme.withPart(_part, paint));

  Future<void> _customColor() async {
    final before = _scheme;
    final color = await showModalBottomSheet<Color>(
      context: context,
      showDragHandle: true,
      builder: (context) => _ColorSheet(
        initial: before[_part].color,
        // Live preview on the model; saved once the sheet is confirmed.
        onChanged: (color) => setState(
          () => _scheme = before.withPart(
            _part,
            before[_part].copyWith(color: color),
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (color == null) {
      setState(() => _scheme = before);
    } else {
      _save(before.withPart(_part, before[_part].copyWith(color: color)));
    }
  }

  // --- Decals ----------------------------------------------------------------

  Decal? get _selectedDecal {
    for (final decal in _scheme.decals) {
      if (decal.id == _selected) return decal;
    }
    return null;
  }

  void _place(Map<String, dynamic> spot) {
    if (_scheme.decals.length >= PaintScheme.maxDecals) {
      showToast(context, '最多 ${PaintScheme.maxDecals} 个贴花');
      return;
    }
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final decal = Decal.placed(spot, _sticker, id: id);
    if (decal == null) return;
    _selected = id;
    _save(_scheme.withDecals([..._scheme.decals, decal]));
  }

  /// Replaces the selected decal; [save] false only previews (slider drags).
  void _updateSelected(Decal Function(Decal) change, {bool save = true}) {
    final selected = _selectedDecal;
    if (selected == null) return;
    final next = _scheme.withDecals([
      for (final decal in _scheme.decals)
        decal.id == selected.id ? change(decal) : decal,
    ]);
    if (save) {
      _save(next);
    } else {
      setState(() => _scheme = next);
    }
  }

  void _pickSticker(Sticker sticker) {
    setState(() => _sticker = sticker);
    _updateSelected((decal) => decal.copyWith(sticker: sticker));
  }

  Future<void> _pickText() async {
    final text = await showDialog<String>(
      context: context,
      builder: (context) => const _TextStickerDialog(),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    final current = _sticker;
    _pickSticker(
      Sticker.text(
        text.trim(),
        current.kind == StickerKind.text ? current.color! : Color(_swatches[0]),
      ),
    );
  }

  void _deleteSelected() {
    final id = _selected;
    setState(() => _selected = null);
    _save(_scheme.withDecals([..._scheme.decals.where((d) => d.id != id)]));
  }

  Future<void> _clearDecals() async {
    if (_scheme.decals.isEmpty) return;
    final ok = await confirmAction(
      context,
      title: '清空贴花',
      confirm: '清空',
      destructive: true,
    );
    if (!ok || !mounted) return;
    setState(() => _selected = null);
    _save(_scheme.withDecals(const []));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('涂装'),
        actions: [
          if (_mode == PaintMode.decals)
            IconButton(
              tooltip: '清空贴花',
              icon: const Icon(Icons.delete_sweep_outlined),
              onPressed: _scheme.decals.isEmpty ? null : _clearDecals,
            ),
          ValueListenableBuilder<List<CartItem>>(
            valueListenable: _cart,
            builder: (context, items, _) => IconButton(
              tooltip: '购物车',
              icon: Badge(
                isLabelVisible: items.isNotEmpty,
                label: Text('${items.length}'),
                child: const Icon(Icons.shopping_cart_outlined),
              ),
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(builder: (_) => const CartPage()),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: RobotModelView(
                jointAngles: widget.angles,
                paint: _scheme,
                paintMode: _mode,
                onPartTap: (part) => _select(part, flash: false),
                onDecalTap: (id) => setState(() => _selected = id),
                onDecalPlace: _place,
                selectedDecal: _mode == PaintMode.decals ? _selected : null,
                highlight: _part,
                highlightSerial: _highlightSerial,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(
                Spacing.lg,
                Spacing.sm,
                Spacing.lg,
                Spacing.md,
              ),
              child: SegmentedButton<PaintMode>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(
                    value: PaintMode.parts,
                    icon: Icon(Icons.format_color_fill),
                    label: Text('颜色'),
                  ),
                  ButtonSegment(
                    value: PaintMode.decals,
                    icon: Icon(Icons.emoji_emotions_outlined),
                    label: Text('贴花'),
                  ),
                ],
                selected: {_mode},
                onSelectionChanged: (selection) =>
                    setState(() => _mode = selection.first),
              ),
            ),
            if (_mode == PaintMode.parts)
              ..._colorPanel(context)
            else
              ..._decalPanel(context),
          ],
        ),
      ),
    );
  }

  List<Widget> _colorPanel(BuildContext context) {
    final theme = Theme.of(context);
    final current = _scheme[_part];
    return [
      SizedBox(
        height: 76,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
          itemCount: paintPresets.length,
          separatorBuilder: (_, _) => const SizedBox(width: Spacing.md),
          itemBuilder: (context, index) {
            final (name, scheme) = paintPresets[index];
            return _PresetButton(
              name: name,
              scheme: scheme,
              selected: scheme.sameColors(_scheme),
              // Presets recolor; the stickers stay.
              onTap: () => _save(_scheme.withColorsOf(scheme)),
            );
          },
        ),
      ),
      const Divider(height: Spacing.lg),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
        child: Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            for (final part in PaintPart.values)
              ChoiceChip(
                avatar: _Dot(color: _scheme[part].color, size: 16),
                label: Text(part.label),
                showCheckmark: false,
                selected: part == _part,
                onSelected: (_) => _select(part),
              ),
          ],
        ),
      ),
      const SizedBox(height: Spacing.md),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
        child: SegmentedButton<PaintFinish>(
          showSelectedIcon: false,
          segments: [
            for (final finish in PaintFinish.values)
              ButtonSegment(value: finish, label: Text(finish.label)),
          ],
          selected: {current.finish},
          onSelectionChanged: (selection) =>
              _paintPart(current.copyWith(finish: selection.first)),
        ),
      ),
      const SizedBox(height: Spacing.md),
      Padding(
        padding: const EdgeInsets.fromLTRB(
          Spacing.lg,
          0,
          Spacing.lg,
          Spacing.md,
        ),
        child: Wrap(
          spacing: Spacing.sm,
          runSpacing: Spacing.sm,
          children: [
            for (final value in _swatches)
              _Swatch(
                color: Color(value),
                selected: current.color.toARGB32() == value,
                onTap: () => _paintPart(current.copyWith(color: Color(value))),
              ),
            Tooltip(
              message: '自定义颜色',
              child: InkResponse(
                onTap: _customColor,
                radius: 20,
                child: Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(color: theme.colorScheme.outline),
                  ),
                  child: const Icon(Icons.colorize, size: 18),
                ),
              ),
            ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(
          Spacing.lg,
          0,
          Spacing.lg,
          Spacing.md,
        ),
        child: FilledButton.icon(
          onPressed: _addToCart,
          icon: const Icon(Icons.add_shopping_cart),
          label: const Text('一键加入购物车'),
        ),
      ),
    ];
  }

  List<Widget> _decalPanel(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selectedDecal;
    final shown = selected?.sticker ?? _sticker;
    final sketch = widget.sketch;
    final doodle = widget.doodle;
    final stickers = <(Sticker, String)>[
      if (sketch != null && !sketch.isEmpty)
        (Sticker.pixels(sketch.toGrid().split('\n')), '画板'),
      if (doodle != null) (Sticker.pixels(doodle.rows), '小蛛的画'),
      for (final emoji in emojiStickers) (Sticker.emoji(emoji), emoji),
    ];
    return [
      SizedBox(
        height: 56,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
          itemCount: stickers.length + 1,
          separatorBuilder: (_, _) => const SizedBox(width: Spacing.sm),
          itemBuilder: (context, index) {
            if (index == 0) {
              return _StickerButton(
                tooltip: '文字',
                selected: shown.kind == StickerKind.text,
                onTap: _pickText,
                child: Text(
                  shown.kind == StickerKind.text ? shown.value! : 'Aa',
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: theme.textTheme.titleSmall,
                ),
              );
            }
            final (sticker, label) = stickers[index - 1];
            return _StickerButton(
              tooltip: label,
              selected: sticker == shown,
              onTap: () => _pickSticker(sticker),
              child: sticker.kind == StickerKind.pixels
                  ? PixelPreview(
                      rows: sticker.rows,
                      size: 36,
                      background: theme.colorScheme.surfaceContainerHighest,
                    )
                  : Text(label, style: theme.textTheme.titleLarge),
            );
          },
        ),
      ),
      if (shown.kind == StickerKind.text)
        SizedBox(
          height: 48,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(
              Spacing.lg,
              Spacing.sm,
              Spacing.lg,
              0,
            ),
            itemCount: _swatches.length,
            separatorBuilder: (_, _) => const SizedBox(width: Spacing.sm),
            itemBuilder: (context, index) {
              final color = Color(_swatches[index]);
              return _Swatch(
                color: color,
                selected: shown.color!.toARGB32() == _swatches[index],
                onTap: () => _pickSticker(shown.withColor(color)),
              );
            },
          ),
        ),
      const Divider(height: Spacing.lg),
      if (selected == null)
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Spacing.lg,
            Spacing.lg,
            Spacing.lg,
            Spacing.xl,
          ),
          child: Text(
            _scheme.decals.length >= PaintScheme.maxDecals ? '贴花已满' : '点模型贴上',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        )
      else ...[
        _DecalSlider(
          icon: Icons.photo_size_select_large,
          tooltip: '大小',
          value: selected.size,
          min: Decal.minSize,
          max: Decal.maxSize,
          onChanged: (v) =>
              _updateSelected((decal) => decal.copyWith(size: v), save: false),
          onChangeEnd: (v) =>
              _updateSelected((decal) => decal.copyWith(size: v)),
        ),
        _DecalSlider(
          icon: Icons.rotate_right,
          tooltip: '旋转',
          value: selected.angle,
          min: 0,
          max: 359,
          onChanged: (v) => _updateSelected(
            (decal) => decal.copyWith(angle: v.roundToDouble()),
            save: false,
          ),
          onChangeEnd: (v) => _updateSelected(
            (decal) => decal.copyWith(angle: v.roundToDouble()),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            Spacing.lg,
            0,
            Spacing.lg,
            Spacing.md,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => setState(() => _selected = null),
                child: const Text('完成'),
              ),
              const SizedBox(width: Spacing.sm),
              OutlinedButton.icon(
                onPressed: _deleteSelected,
                icon: const Icon(Icons.delete_outline),
                label: const Text('删除'),
              ),
            ],
          ),
        ),
      ],
    ];
  }
}

class _StickerButton extends StatelessWidget {
  const _StickerButton({
    required this.tooltip,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(Radii.md),
        child: Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(Spacing.xs),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(Radii.md),
            border: Border.all(
              color: selected ? colors.primary : colors.outlineVariant,
              width: selected ? 2 : 1,
            ),
          ),
          child: FittedBox(child: child),
        ),
      ),
    );
  }
}

class _DecalSlider extends StatelessWidget {
  const _DecalSlider({
    required this.icon,
    required this.tooltip,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onChangeEnd,
  });

  final IconData icon;
  final String tooltip;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
    child: Row(
      children: [
        Tooltip(message: tooltip, child: Icon(icon, size: 20)),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ],
    ),
  );
}

class _TextStickerDialog extends StatefulWidget {
  const _TextStickerDialog();

  @override
  State<_TextStickerDialog> createState() => _TextStickerDialogState();
}

class _TextStickerDialogState extends State<_TextStickerDialog> {
  final _field = TextEditingController();

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('文字贴花'),
    content: TextField(
      controller: _field,
      autofocus: true,
      maxLength: Sticker.maxText,
      decoration: const InputDecoration(hintText: '例如 007'),
      onSubmitted: (text) => Navigator.pop(context, text),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, _field.text),
        child: const Text('确定'),
      ),
    ],
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: color,
      shape: BoxShape.circle,
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
  );
}

class _Swatch extends StatelessWidget {
  const _Swatch({
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkResponse(
      onTap: onTap,
      radius: 20,
      child: Container(
        width: 32,
        height: 32,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? colors.primary : colors.outlineVariant,
            width: selected ? 3 : 1,
          ),
        ),
      ),
    );
  }
}

/// A preset as a ring of its shell, leg and servo colors over its name.
class _PresetButton extends StatelessWidget {
  const _PresetButton({
    required this.name,
    required this.scheme,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final PaintScheme scheme;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(Radii.md),
      child: Padding(
        padding: const EdgeInsets.all(Spacing.xs),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 44,
              height: 44,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? theme.colorScheme.primary
                      : theme.colorScheme.outlineVariant,
                  width: selected ? 3 : 1,
                ),
              ),
              child: CustomPaint(
                painter: _PresetPainter([
                  scheme[PaintPart.top].color,
                  scheme[PaintPart.thigh].color,
                  scheme[PaintPart.frame].color,
                  scheme[PaintPart.servo].color,
                ]),
              ),
            ),
            const SizedBox(height: Spacing.xs),
            Text(name, style: theme.textTheme.labelSmall),
          ],
        ),
      ),
    );
  }
}

class _PresetPainter extends CustomPainter {
  _PresetPainter(this.colors);

  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final sweep = 2 * 3.141592653589793 / colors.length;
    for (var i = 0; i < colors.length; i++) {
      canvas.drawArc(
        rect,
        -3.141592653589793 / 2 + i * sweep,
        sweep,
        true,
        Paint()..color = colors[i],
      );
    }
  }

  @override
  bool shouldRepaint(_PresetPainter old) => old.colors != colors;
}

/// Hue, saturation and brightness sliders; pops the chosen color.
class _ColorSheet extends StatefulWidget {
  const _ColorSheet({required this.initial, required this.onChanged});

  final Color initial;
  final ValueChanged<Color> onChanged;

  @override
  State<_ColorSheet> createState() => _ColorSheetState();
}

class _ColorSheetState extends State<_ColorSheet> {
  late HSVColor _hsv = HSVColor.fromColor(widget.initial);

  void _set(HSVColor hsv) {
    setState(() => _hsv = hsv);
    widget.onChanged(hsv.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Spacing.lg,
          0,
          Spacing.lg,
          Spacing.lg,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _Dot(color: _hsv.toColor(), size: 32),
                const SizedBox(width: Spacing.md),
                Expanded(
                  child: Text('自定义颜色', style: theme.textTheme.titleMedium),
                ),
                Text(
                  colorToHex(_hsv.toColor()).toUpperCase(),
                  style: theme.textTheme.labelSmall,
                ),
              ],
            ),
            const SizedBox(height: Spacing.md),
            _slider('色相', _hsv.hue, 360, (v) => _set(_hsv.withHue(v))),
            _slider(
              '饱和',
              _hsv.saturation,
              1,
              (v) => _set(_hsv.withSaturation(v)),
            ),
            _slider('明度', _hsv.value, 1, (v) => _set(_hsv.withValue(v))),
            const SizedBox(height: Spacing.sm),
            FilledButton(
              onPressed: () => Navigator.pop(context, _hsv.toColor()),
              child: const Text('确定'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _slider(
    String label,
    double value,
    double max,
    ValueChanged<double> onChanged,
  ) => Row(
    children: [
      SizedBox(width: 40, child: Text(label)),
      Expanded(
        child: Slider(value: value, max: max, onChanged: onChanged),
      ),
    ],
  );
}
