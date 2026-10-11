import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';

/// One paint colour: its swatch, the character it becomes in the prompt and
/// its Chinese name for the prompt's legend.
class PixelColor {
  const PixelColor(this.color, this.symbol, this.name);

  final Color color;
  final String symbol;
  final String name;
}

/// The drawing palette. These are the picture's content, not UI styling.
const pixelPalette = [
  PixelColor(Color(0xff111111), 'K', '黑'),
  PixelColor(Color(0xfff5f5f5), 'W', '白'),
  PixelColor(Color(0xffe53935), 'R', '红'),
  PixelColor(Color(0xfffb8c00), 'O', '橙'),
  PixelColor(Color(0xfffdd835), 'Y', '黄'),
  PixelColor(Color(0xff43a047), 'G', '绿'),
  PixelColor(Color(0xff1e88e5), 'B', '蓝'),
  PixelColor(Color(0xff8e24aa), 'P', '紫'),
  PixelColor(Color(0xff6d4c41), 'N', '棕'),
  PixelColor(Color(0xfff48fb1), 'I', '粉'),
];

/// Character for an empty pixel in the prompt.
const emptySymbol = '.';

/// A 16×16 pixel drawing. Each cell holds a [pixelPalette] index, or null
/// when empty. Strokes are undoable as a whole.
class PixelSketch extends ChangeNotifier {
  static const size = 16;

  final List<int?> _cells = List.filled(size * size, null);
  final _undo = <List<int?>>[];

  int? at(int x, int y) => _cells[y * size + x];

  bool get isEmpty => _cells.every((cell) => cell == null);
  bool get canUndo => _undo.isNotEmpty;

  /// Snapshot for [undo]; call once at the start of each stroke.
  void beginStroke() {
    _undo.add(List.of(_cells));
    if (_undo.length > 50) _undo.removeAt(0);
  }

  /// Paints one cell; a null [color] erases it.
  void paint(int x, int y, int? color) {
    if (x < 0 || y < 0 || x >= size || y >= size) return;
    final i = y * size + x;
    if (_cells[i] == color) return;
    _cells[i] = color;
    notifyListeners();
  }

  /// Paints cell `y * 16 + x` with a palette [symbol] (anything else
  /// erases).
  void paintCell(int cell, String symbol) {
    final index = pixelPalette.indexWhere((c) => c.symbol == symbol);
    paint(cell % size, cell ~/ size, index < 0 ? null : index);
  }

  void undo() {
    if (_undo.isEmpty) return;
    _cells.setAll(0, _undo.removeLast());
    notifyListeners();
  }

  void clear() {
    if (isEmpty) return;
    beginStroke();
    _cells.fillRange(0, _cells.length, null);
    notifyListeners();
  }

  /// Replaces the drawing with [rows] (as made by [toGrid]); unknown
  /// symbols become empty. Undoable.
  void load(List<String> rows) {
    beginStroke();
    for (var y = 0; y < size; y++) {
      final row = y < rows.length ? rows[y] : '';
      for (var x = 0; x < size; x++) {
        final symbol = x < row.length ? row[x] : emptySymbol;
        final index = pixelPalette.indexWhere((c) => c.symbol == symbol);
        _cells[y * size + x] = index < 0 ? null : index;
      }
    }
    notifyListeners();
  }

  /// The drawing as 16 lines of 16 characters, top row first.
  String toGrid() => [
    for (var y = 0; y < size; y++)
      [
        for (var x = 0; x < size; x++)
          switch (at(x, y)) {
            final c? => pixelPalette[c].symbol,
            null => emptySymbol,
          },
      ].join(),
  ].join('\n');

  /// The question for a text-only model: the grid plus a legend of only the
  /// colours that are used.
  String toPrompt() {
    final used = {for (final c in _cells) ?c}.toList()..sort();
    final legend = [
      '$emptySymbol=空白',
      for (final c in used)
        '${pixelPalette[c].symbol}=${pixelPalette[c].name}色',
    ].join('，');
    return '下面是一幅 16×16 的像素画，每行 16 个字符，每个字符是一个像素，'
        '第一行是画面顶部。\n'
        '图例：$legend\n'
        '```\n${toGrid()}\n```\n'
        '请根据形状和颜色判断画的是什么。第一行只写答案（一个词），'
        '第二行用一句话说明理由。';
  }
}
