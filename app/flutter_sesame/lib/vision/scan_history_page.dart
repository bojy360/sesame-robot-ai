import 'package:flutter/material.dart';

import '../ui/ui.dart';
import 'scan_history.dart';
import 'world_view.dart';

String _date(DateTime time) {
  final t = time.toLocal();
  String n(int v) => v.toString().padLeft(2, '0');
  return '${t.year}-${n(t.month)}-${n(t.day)} ${n(t.hour)}:${n(t.minute)}:${n(t.second)}';
}

class ScanHistoryPage extends StatefulWidget {
  const ScanHistoryPage({super.key, this.store});
  final ScanHistoryStore? store;
  @override
  State<ScanHistoryPage> createState() => _ScanHistoryPageState();
}

class _ScanHistoryPageState extends State<ScanHistoryPage> {
  ScanHistoryStore get _store => widget.store ?? ScanHistoryStore.shared;
  late Future<List<ScanRecord>> _records;
  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    _records = _store.list();
    _records.ignore();
  }

  Future<void> _delete(ScanRecord record) async {
    final confirmed = await confirmAction(
      context,
      title: '删除点云',
      message: '删除后无法恢复。',
      confirm: '删除',
      destructive: true,
    );
    if (!confirmed) return;
    try {
      await _store.delete(record);
      if (mounted) setState(_reload);
    } catch (_) {
      if (mounted) showToast(context, '删除失败');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('点云历史'),
      actions: [
        IconButton(
          tooltip: '刷新',
          onPressed: () => setState(_reload),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<ScanRecord>>(
      future: _records,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(_reload),
              child: const Text('读取失败，重试'),
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final records = snapshot.data!;
        if (records.isEmpty) {
          return const EmptyState(icon: Icons.history, text: '暂无点云');
        }
        return ListView.builder(
          itemCount: records.length,
          itemBuilder: (context, index) {
            final record = records[index];
            return ListTile(
              leading: const Icon(Icons.scatter_plot_outlined),
              title: Text(_date(record.created)),
              subtitle: Text(
                '${record.pointCount} 点 · ${record.complete ? '已完成' : '未完成'}',
              ),
              trailing: IconButton(
                tooltip: '删除',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(record),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      _ScanDetailPage(record: record, store: _store),
                ),
              ),
            );
          },
        );
      },
    ),
  );
}

class _ScanDetailPage extends StatefulWidget {
  const _ScanDetailPage({required this.record, required this.store});
  final ScanRecord record;
  final ScanHistoryStore store;
  @override
  State<_ScanDetailPage> createState() => _ScanDetailPageState();
}

class _ScanDetailPageState extends State<_ScanDetailPage> {
  final _world = VisionWorldController();
  late Future<void> _loading;
  @override
  void initState() {
    super.initState();
    _loading = _load();
  }

  Future<void> _load() {
    final loading = widget.store.read(widget.record).then(_world.restore);
    // A retry can fail before the next frame attaches the FutureBuilder.
    loading.ignore();
    return loading;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('历史点云'),
      actions: [
        IconButton(
          tooltip: '居中',
          icon: const Icon(Icons.center_focus_strong),
          onPressed: _world.fit,
        ),
      ],
    ),
    body: FutureBuilder<void>(
      future: _loading,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(
            child: TextButton(
              onPressed: () => setState(() {
                _loading = _load();
              }),
              child: const Text('读取失败，重试'),
            ),
          );
        }
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: Text(
                '${_date(widget.record.created)} · ${widget.record.pointCount} 点',
              ),
            ),
            Expanded(child: VisionWorldView(controller: _world)),
          ],
        );
      },
    ),
  );
}
