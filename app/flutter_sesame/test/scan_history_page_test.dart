import 'package:flutter/material.dart';
import 'package:flutter_sesame/ui/ui.dart';
import 'package:flutter_sesame/vision/scan_history.dart';
import 'package:flutter_sesame/vision/scan_history_page.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryHistory extends ScanHistoryStore {
  final records = <ScanRecord>[];
  @override
  Future<List<ScanRecord>> list() async => List.of(records);
  @override
  Future<PointCloudSnapshot> read(ScanRecord record) async =>
      throw const FormatException('损坏');
  @override
  Future<void> delete(ScanRecord record) async => records.remove(record);
}

void main() {
  testWidgets('history shows empty state and requires confirmation to delete', (
    tester,
  ) async {
    final store = MemoryHistory();
    store.records.add(
      ScanRecord(
        id: '123-0',
        created: DateTime(2026, 10, 20, 12, 34, 56),
        pointCount: 12345,
        complete: false,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        home: ScanHistoryPage(store: store),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('12345 点 · 未完成'), findsOneWidget);
    expect(find.text('2026-10-20 12:34:56'), findsOneWidget);
    await tester.tap(find.text('2026-10-20 12:34:56'));
    await tester.pumpAndSettle();
    expect(find.text('读取失败，重试'), findsOneWidget);
    await tester.tap(find.text('读取失败，重试'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(store.records, hasLength(1));
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(store.records, isEmpty);
    expect(find.text('暂无点云'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
