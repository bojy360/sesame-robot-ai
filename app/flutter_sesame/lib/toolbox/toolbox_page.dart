import 'package:flutter/material.dart';

import '../ui/ui.dart';
import 'mini_app.dart';
import 'mini_app_sheet.dart';

/// 工具箱 tab: the small H5 apps made in the agent chat, as a grid of
/// icons. Tap opens one, long press deletes it; [onCreate] goes to the
/// chat to make a new one.
class ToolboxPage extends StatefulWidget {
  const ToolboxPage({super.key, required this.onCreate, this.store});

  final VoidCallback onCreate;
  final MiniAppStore? store;

  @override
  State<ToolboxPage> createState() => _ToolboxPageState();
}

class _ToolboxPageState extends State<ToolboxPage> {
  late final _store = widget.store ?? MiniAppStore.shared;

  @override
  void initState() {
    super.initState();
    _store.load();
  }

  Future<void> _delete(MiniApp app) async {
    final ok = await confirmAction(
      context,
      title: '删除「${app.name}」',
      confirm: '删除',
      destructive: true,
    );
    if (ok) await _store.remove(app.id);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('工具箱'),
      actions: [
        IconButton(
          tooltip: '新建应用',
          icon: const Icon(Icons.add_rounded),
          onPressed: widget.onCreate,
        ),
      ],
    ),
    body: ListenableBuilder(
      listenable: _store,
      builder: (context, _) {
        if (!_store.loaded) {
          return const EmptyState(icon: Icons.apps, text: '加载中…', busy: true);
        }
        final apps = _store.apps.reversed.toList();
        if (apps.isEmpty) {
          return EmptyState(
            icon: Icons.apps_rounded,
            text: '暂无小应用',
            action: FilledButton.tonal(
              onPressed: widget.onCreate,
              child: const Text('让小蛛做'),
            ),
          );
        }
        return GridView.builder(
          padding: const EdgeInsets.all(Spacing.lg),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 88,
            mainAxisSpacing: Spacing.lg,
            crossAxisSpacing: Spacing.sm,
            childAspectRatio: 0.8,
          ),
          itemCount: apps.length,
          itemBuilder: (context, index) => _AppIcon(
            app: apps[index],
            onTap: () => showMiniApp(context, apps[index]),
            onLongPress: () => _delete(apps[index]),
          ),
        );
      },
    ),
  );
}

class _AppIcon extends StatelessWidget {
  const _AppIcon({
    required this.app,
    required this.onTap,
    required this.onLongPress,
  });

  final MiniApp app;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(Radii.md),
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(Radii.lg),
            ),
            child: Text(app.icon, style: theme.textTheme.headlineSmall),
          ),
          const SizedBox(height: Spacing.xs),
          Text(
            app.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
