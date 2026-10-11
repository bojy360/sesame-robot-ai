import 'package:flutter/material.dart';
import 'package:flutter_sesame/sketch/sketch_page.dart';
import 'package:flutter_sesame/ui/ui.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('dragging down on the canvas paints instead of scrolling', (
    tester,
  ) async {
    // Short screen, so the page itself can scroll.
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const SketchPage()),
    );
    final undo = find.widgetWithIcon(IconButton, Icons.undo);
    expect(tester.widget<IconButton>(undo).onPressed, isNull);

    final canvas = tester.getRect(find.bySemanticsLabel('像素画布'));
    await tester.dragFrom(
      canvas.topCenter + const Offset(0, 20),
      const Offset(0, 200),
    );
    await tester.pumpAndSettle();

    final scroll = tester.state<ScrollableState>(find.byType(Scrollable).first);
    expect(scroll.position.pixels, 0);
    expect(tester.widget<IconButton>(undo).onPressed, isNotNull);
  });

  testWidgets('switches between local and DeepSeek', (tester) async {
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.dark(), home: const SketchPage()),
    );
    await tester.ensureVisible(find.text('DeepSeek'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DeepSeek'));
    await tester.pump();
    final segmented = tester.widget<SegmentedButton<Object>>(
      find.byWidgetPredicate((w) => w is SegmentedButton),
    );
    expect(segmented.selected.single.toString(), contains('deepSeek'));
  });
}
