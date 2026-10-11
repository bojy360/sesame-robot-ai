import 'package:flutter_sesame/sketch/pixel_sketch.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('grid maps colours to symbols, top row first', () {
    final sketch = PixelSketch()
      ..beginStroke()
      ..paint(0, 0, 2)
      ..paint(15, 15, 4)
      ..paint(16, 0, 1); // Out of bounds: ignored.
    final rows = sketch.toGrid().split('\n');
    expect(rows, hasLength(16));
    expect(rows.every((row) => row.length == 16), isTrue);
    expect(rows.first, 'R${'.' * 15}');
    expect(rows.last, '${'.' * 15}Y');
  });

  test('prompt legend lists only used colours', () {
    final sketch = PixelSketch()..paint(3, 3, 5);
    final prompt = sketch.toPrompt();
    expect(prompt, contains('.=空白，G=绿色'));
    expect(prompt, isNot(contains('R=红色')));
  });

  test('undo restores the previous stroke and clear is undoable', () {
    final sketch = PixelSketch()
      ..beginStroke()
      ..paint(1, 1, 0)
      ..paint(2, 1, 0);
    expect(sketch.isEmpty, isFalse);
    sketch.clear();
    expect(sketch.isEmpty, isTrue);
    sketch.undo();
    expect(sketch.at(2, 1), 0);
    sketch.undo();
    expect(sketch.isEmpty, isTrue);
    expect(sketch.canUndo, isFalse);
  });
}
