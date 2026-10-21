import 'package:flutter/material.dart';

import '../ui/ui.dart';
import '../cloud/deepseek.dart';
import '../house/house_builder.dart';
import '../house/robot_house.dart';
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
  bool _buildingHouse = false;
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

  Future<void> _buildHouse() async {
    if (!scanSceneGenerationEnabled || _buildingHouse) return;
    setState(() => _buildingHouse = true);
    try {
      final agreed = await confirmAction(
        context,
        title: '建造小屋',
        message: '将这份历史点云的多视图发给 DeepSeek，生成后替换首页小屋。',
        confirm: '建造',
      );
      if (!agreed || !mounted) return;
      final scan = await _world.snapshot();
      if (!scan.usable) throw StateError('点云中没有足够的立体轮廓');
      final views = await _world.captureEvidence(scan);
      if (!mounted) return;
      await HouseStore.shared.load();
      await HouseBuilder().build(scan, views: views);
      if (mounted) showToast(context, '小屋已搬到首页');
    } catch (error) {
      if (mounted) {
        showToast(
          context,
          '建造失败：${error is StateError ? error.message : DeepSeekService.describeError(error)}',
        );
      }
    } finally {
      if (mounted) setState(() => _buildingHouse = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_buildingHouse,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('历史点云'),
        bottom: _buildingHouse
            ? const PreferredSize(
                preferredSize: Size.fromHeight(2),
                child: LinearProgressIndicator(),
              )
            : null,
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
              if (scanSceneGenerationEnabled)
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: FilledButton.icon(
                      onPressed:
                          _buildingHouse || widget.record.pointCount < 200
                          ? null
                          : _buildHouse,
                      icon: const Icon(Icons.cottage_outlined),
                      label: Text(_buildingHouse ? '建造中…' : '建造小屋'),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ),
  );
}
