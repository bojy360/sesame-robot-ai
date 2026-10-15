import 'package:flutter/material.dart';

import '../robot_model_view.dart';
import '../robot_pose.dart';
import '../ui/ui.dart';
import 'paint_scheme.dart';

/// Colors a swatch row offers for any part.
const _swatches = <int>[
  0xfff4f4f0, 0xffd3d8dd, 0xff8a9099, 0xff3c424b, 0xff1c1c1e, //
  0xfff28c28, 0xffe53935, 0xffff2e88, 0xffffb3c7, 0xffd4a537,
  0xfffff1a8, 0xff7cb342, 0xff5b6b3a, 0xff00e5ff, 0xff1e88e5,
  0xffa8e6ff, 0xff7e57c2, 0xffc7b8ff,
];

/// Per-part paint job editor. Every change is saved and shown on the
/// robot model elsewhere in the App.
class PaintPage extends StatefulWidget {
  const PaintPage({super.key, this.angles = standPose});

  final Map<String, num> angles;

  @override
  State<PaintPage> createState() => _PaintPageState();
}

class _PaintPageState extends State<PaintPage> {
  final _store = PaintStore.shared;
  late PaintScheme _scheme = _store.value;
  PaintPart _part = PaintPart.top;
  int _highlightSerial = 0;

  @override
  void initState() {
    super.initState();
    _store.load().then((_) {
      if (mounted) setState(() => _scheme = _store.value);
    });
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final current = _scheme[_part];
    return Scaffold(
      appBar: AppBar(title: const Text('涂装')),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: RobotModelView(
                jointAngles: widget.angles,
                paint: _scheme,
                paintMode: true,
                onPartTap: (part) => _select(part, flash: false),
                highlight: _part,
                highlightSerial: _highlightSerial,
              ),
            ),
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
                    selected: scheme == _scheme,
                    onTap: () => _save(scheme),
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
                      onTap: () =>
                          _paintPart(current.copyWith(color: Color(value))),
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
          ],
        ),
      ),
    );
  }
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
