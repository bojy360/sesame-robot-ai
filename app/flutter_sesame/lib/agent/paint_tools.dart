import '../paint/paint_scheme.dart';
import 'agent_tool.dart';

/// Tools that read and change the robot's paint job ([PaintStore]); the
/// stickers stay as they are.
List<AgentTool> paintTools([PaintStore? store]) {
  final paint = store ?? PaintStore.shared;
  final presetNames = [for (final (name, _) in paintPresets) name];
  final partNames = [for (final part in PaintPart.values) part.name];
  final finishNames = [for (final finish in PaintFinish.values) finish.name];

  Future<PaintScheme> current() async {
    // Loaded first, so a change does not drop the saved stickers.
    await paint.load();
    return paint.value;
  }

  return [
    AgentTool(
      name: 'get_paint',
      description: '查看小蛛现在的涂装：套用的预设、每个部位的颜色和质感、贴纸数量。',
      run: (_) async {
        final scheme = await current();
        final preset = paintPresets
            .where((p) => p.$2.sameColors(scheme))
            .firstOrNull;
        return AgentToolResult.ok('查看涂装', {
          'preset': preset?.$1,
          'parts': {
            for (final part in PaintPart.values)
              part.name: {
                'label': part.label,
                'color': colorToHex(scheme[part].color),
                'finish': scheme[part].finish.name,
              },
          },
          'stickers': scheme.decals.length,
        });
      },
    ),
    AgentTool(
      name: 'set_paint_preset',
      description: '把小蛛整体换成一套预设涂装，贴纸保留。「原厂」是出厂的样子。',
      parameters: {
        'type': 'object',
        'properties': {
          'preset': {'type': 'string', 'enum': presetNames},
        },
        'required': ['preset'],
      },
      run: (args) async {
        final name = args['preset'];
        final preset = paintPresets.where((p) => p.$1 == name).firstOrNull;
        if (preset == null) {
          return AgentToolResult.failed('换涂装', '没有预设「$name」');
        }
        await paint.save((await current()).withColorsOf(preset.$2));
        return AgentToolResult.ok('涂装 → ${preset.$1}', {'preset': preset.$1});
      },
    ),
    AgentTool(
      name: 'paint_parts',
      description:
          '给小蛛的部位上色。部位：top 顶盖、bottom 底盖、frame 骨架、'
          'thigh 大腿、shin 小腿、servo 舵机。质感：matte 哑光、gloss 亮面、'
          'metal 金属、glow 荧光；不给质感时保持原来的。',
      parameters: {
        'type': 'object',
        'properties': {
          'changes': {
            'type': 'array',
            'minItems': 1,
            'items': {
              'type': 'object',
              'properties': {
                'part': {'type': 'string', 'enum': partNames},
                'color': {
                  'type': 'string',
                  'description': '#rrggbb，例如 #ff3366',
                },
                'finish': {'type': 'string', 'enum': finishNames},
              },
              'required': ['part'],
            },
          },
        },
        'required': ['changes'],
      },
      run: (args) async {
        final changes = args['changes'];
        if (changes is! List || changes.isEmpty) {
          return const AgentToolResult.failed('改颜色', '没有要改的部位');
        }
        var scheme = await current();
        final painted = <PaintPart>[];
        for (final change in changes) {
          if (change is! Map) continue;
          final part = PaintPart.byName('${change['part']}');
          if (part == null) {
            return AgentToolResult.failed('改颜色', '没有部位「${change['part']}」');
          }
          final color = change['color'] == null
              ? null
              : colorFromHex(change['color']);
          if (change['color'] != null && color == null) {
            return AgentToolResult.failed(
              '改颜色',
              '颜色要写成 #rrggbb：${change['color']}',
            );
          }
          final finish = PaintFinish.values
              .where((f) => f.name == change['finish'])
              .firstOrNull;
          scheme = scheme.withPart(
            part,
            scheme[part].copyWith(color: color, finish: finish),
          );
          painted.add(part);
        }
        await paint.save(scheme);
        return AgentToolResult.ok(
          '改色：${painted.map((p) => p.label).toSet().join('、')}',
          {
            'parts': {
              for (final part in painted) part.name: scheme[part].toJson(),
            },
          },
        );
      },
    ),
  ];
}
