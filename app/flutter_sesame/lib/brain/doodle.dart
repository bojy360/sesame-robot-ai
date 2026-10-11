import 'dart:convert';
import 'dart:math' as math;

import 'mind_state.dart';

/// Canvas side, matching `PixelSketch.size`.
const doodleSize = 16;

/// Symbol of an empty (or erased) pixel, matching `emptySymbol`.
const _empty = '.';

/// What pushes the robot to draw on its own. It is only a hint: DeepSeek
/// decides what the picture actually says.
enum DoodleMotive {
  miss('很想主人'),
  hungry('有点饿，想吃东西'),
  happy('心情很好'),
  sleepy('困了');

  const DoodleMotive(this.label);
  final String label;
}

/// One stroke of a drawing: what the robot said while drawing it, its
/// colour symbol (`.` erases) and the pixels in drawing order, as
/// `y * 16 + x`.
class DoodleStroke {
  const DoodleStroke({
    required this.say,
    required this.symbol,
    required this.cells,
  });

  final String say;
  final String symbol;
  final List<int> cells;

  Map<String, Object?> toJson() => {'say': say, 'c': symbol, 'p': cells};

  static DoodleStroke? fromJson(Object? json) {
    if (json is! Map) return null;
    final cells = json['p'];
    final symbol = json['c'];
    if (cells is! List || symbol is! String) return null;
    return DoodleStroke(
      say: json['say'] as String? ?? '',
      symbol: symbol,
      cells: [
        for (final c in cells)
          if (c is int && c >= 0 && c < doodleSize * doodleSize) c,
      ],
    );
  }
}

/// A picture the robot drew for the owner, stroke by stroke.
class Doodle {
  Doodle({
    required this.time,
    required this.title,
    required this.intent,
    required this.caption,
    required this.strokes,
  });

  final DateTime time;

  /// What it is a picture of ("鸡腿").
  final String title;

  /// What the robot wanted to say with it ("想吃东西").
  final String intent;

  /// Its words to the owner.
  final String caption;
  final List<DoodleStroke> strokes;

  /// The finished picture as 16 rows of symbols.
  late final List<String> rows = paintStrokes(strokes);

  Map<String, Object?> toJson() => {
    'time': time.millisecondsSinceEpoch,
    'title': title,
    'intent': intent,
    'caption': caption,
    'strokes': [for (final s in strokes) s.toJson()],
  };

  static Doodle? fromJson(Object? json) {
    if (json is! Map) return null;
    final time = json['time'];
    final strokes = json['strokes'];
    if (time is! int || strokes is! List) return null;
    return Doodle(
      time: DateTime.fromMillisecondsSinceEpoch(time),
      title: json['title'] as String? ?? '',
      intent: json['intent'] as String? ?? '',
      caption: json['caption'] as String? ?? '',
      strokes: [for (final s in strokes) ?DoodleStroke.fromJson(s)],
    );
  }
}

/// Applies [strokes] in order to an empty canvas.
List<String> paintStrokes(Iterable<DoodleStroke> strokes) {
  final cells = List.filled(doodleSize * doodleSize, _empty);
  for (final stroke in strokes) {
    for (final c in stroke.cells) {
      cells[c] = stroke.symbol;
    }
  }
  return [
    for (var y = 0; y < doodleSize; y++)
      cells.sublist(y * doodleSize, (y + 1) * doodleSize).join(),
  ];
}

/// The pixels of one shape from the model, in the order a hand would draw
/// them, clipped to the canvas. Shapes are lists:
/// `["dot",x,y]`, `["line",x1,y1,x2,y2]`, `["rect",x,y,w,h]` (filled),
/// `["circle",cx,cy,r]` (filled) and `["ring",cx,cy,r]` (outline).
/// Unknown or malformed shapes give no pixels.
List<int> rasterizeShape(Object? shape) {
  if (shape is! List || shape.isEmpty) return const [];
  final args = [
    for (final a in shape.skip(1))
      if (a is num) a.round() else null,
  ];
  if (args.contains(null)) return const [];
  final n = args.cast<int>();
  final out = <int>[];
  final seen = <int>{};
  void put(int x, int y) {
    if (x < 0 || y < 0 || x >= doodleSize || y >= doodleSize) return;
    final c = y * doodleSize + x;
    if (seen.add(c)) out.add(c);
  }

  switch ((shape.first, n.length)) {
    case ('dot', >= 2):
      // Several dots may follow: ["dot",x1,y1,x2,y2,…].
      for (var i = 0; i + 1 < n.length; i += 2) {
        put(n[i], n[i + 1]);
      }
    case ('line', 4):
      var (x, y) = (n[0], n[1]);
      final (x1, y1) = (n[2], n[3]);
      final dx = (x1 - x).abs(), sx = x < x1 ? 1 : -1;
      final dy = -(y1 - y).abs(), sy = y < y1 ? 1 : -1;
      var err = dx + dy;
      for (var guard = 0; guard < 64; guard++) {
        put(x, y);
        if (x == x1 && y == y1) break;
        final e2 = 2 * err;
        if (e2 >= dy) {
          err += dy;
          x += sx;
        }
        if (e2 <= dx) {
          err += dx;
          y += sy;
        }
      }
    case ('rect', 4):
      for (var y = n[1]; y < n[1] + n[3] && y < doodleSize; y++) {
        for (var x = n[0]; x < n[0] + n[2] && x < doodleSize; x++) {
          put(x, y);
        }
      }
    case ('circle', 3) || ('ring', 3):
      final (cx, cy, r) = (n[0], n[1], n[2].clamp(0, doodleSize));
      final ring = shape.first == 'ring';
      for (var y = cy - r; y <= cy + r; y++) {
        for (var x = cx - r; x <= cx + r; x++) {
          final d = math.sqrt(math.pow(x - cx, 2) + math.pow(y - cy, 2));
          if (ring ? (d - r).abs() < 0.6 : d <= r + 0.4) put(x, y);
        }
      }
  }
  return out;
}

/// One line of the model's reply: the header or a stroke.
sealed class DoodleLine {
  const DoodleLine();

  /// Parses one JSON line, or null for anything else (code fences, prose).
  static DoodleLine? parse(String line, Set<String> symbols) {
    final text = line.trim();
    if (!text.startsWith('{')) return null;
    final Object? json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      return null;
    }
    if (json is! Map) return null;
    if (json['title'] is String) {
      return DoodleHeader(
        title: (json['title'] as String).trim(),
        intent: (json['intent'] as String? ?? '').trim(),
        caption: (json['caption'] as String? ?? '').trim(),
      );
    }
    final color = json['color'];
    final shapes = json['shapes'];
    if (color is! String || !symbols.contains(color) || shapes is! List) {
      return null;
    }
    final cells = <int>[];
    for (final shape in shapes) {
      for (final c in rasterizeShape(shape)) {
        if (!cells.contains(c)) cells.add(c);
      }
    }
    if (cells.isEmpty) return null;
    return DoodleStrokeLine(
      DoodleStroke(
        say: (json['say'] as String? ?? '').trim(),
        symbol: color,
        cells: cells,
      ),
    );
  }
}

class DoodleHeader extends DoodleLine {
  const DoodleHeader({
    required this.title,
    required this.intent,
    required this.caption,
  });

  final String title;
  final String intent;
  final String caption;
}

class DoodleStrokeLine extends DoodleLine {
  const DoodleStrokeLine(this.stroke);
  final DoodleStroke stroke;
}

/// What the robot feels like drawing about right now, weighted by its
/// drives, or null when nothing is pressing enough. Mealtimes make it
/// think of food too.
DoodleMotive? pickDoodleMotive(
  MindState state,
  DateTime now, {
  math.Random? random,
}) {
  final hour = now.hour;
  final mealtime = (hour >= 11 && hour < 13) || (hour >= 17 && hour < 19);
  final night = hour >= 22 || hour < 6;
  final weights = <DoodleMotive, double>{
    if (state.social > 0.55) DoodleMotive.miss: state.social * 2,
    if (state.energy < 0.4 || mealtime)
      DoodleMotive.hungry: (1 - state.energy) + (mealtime ? 0.8 : 0),
    if (state.valence > 0.35) DoodleMotive.happy: state.valence,
    if (night && state.energy < 0.5) DoodleMotive.sleepy: 1 - state.energy,
  };
  if (weights.isEmpty) return null;
  final total = weights.values.fold<double>(0, (a, b) => a + b);
  var roll = (random ?? math.Random()).nextDouble() * total;
  for (final entry in weights.entries) {
    roll -= entry.value;
    if (roll <= 0) return entry.key;
  }
  return weights.keys.last;
}
