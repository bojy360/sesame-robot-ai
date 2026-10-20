import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../hybrid_web_view.dart';
import '../ui/ui.dart';
import 'mini_app.dart';

/// Recent JavaScript errors of each app (by id) since it was last opened,
/// so the agent can see why an app does not work.
final miniAppErrors = <String, List<String>>{};

const _maxErrors = 8;

/// Opens [app] like a mini program: a sheet slides up from the bottom with
/// the page, and the capsule at the top right reloads or closes it.
Future<void> showMiniApp(BuildContext context, MiniApp app) =>
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.94,
        child: MiniAppView(app: app),
      ),
    );

class MiniAppView extends StatefulWidget {
  const MiniAppView({super.key, required this.app});

  final MiniApp app;

  @override
  State<MiniAppView> createState() => _MiniAppViewState();
}

class _MiniAppViewState extends State<MiniAppView> {
  late final WebViewController _web;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    final errors = miniAppErrors[widget.app.id] = [];
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..setOnConsoleMessage((message) {
        if (message.level != JavaScriptLogLevel.error) return;
        errors.add(message.message);
        if (errors.length > _maxErrors) errors.removeAt(0);
      })
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            if (mounted) setState(() => _loading = false);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame ?? false) {
              errors.add('加载失败：${error.description}');
            }
          },
        ),
      );
    _load();
  }

  void _load() =>
      _web.loadHtmlString(widget.app.html, baseUrl: widget.app.baseUrl);

  void _reload() {
    miniAppErrors[widget.app.id]?.clear();
    setState(() => _loading = true);
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      children: [
        SizedBox(
          height: 52,
          child: Row(
            children: [
              const SizedBox(width: Spacing.lg),
              Text(widget.app.icon, style: theme.textTheme.titleMedium),
              const SizedBox(width: Spacing.sm),
              Expanded(
                child: Text(
                  widget.app.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              _Capsule(
                onReload: _reload,
                onClose: () => Navigator.of(context).pop(),
              ),
              const SizedBox(width: Spacing.md),
            ],
          ),
        ),
        if (_loading)
          const LinearProgressIndicator(minHeight: 2)
        else
          const SizedBox(height: 2),
        Expanded(child: HybridWebView(controller: _web)),
      ],
    );
  }
}

/// The mini-program capsule: reload and close.
class _Capsule extends StatelessWidget {
  const _Capsule({required this.onReload, required this.onClose});

  final VoidCallback onReload;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const style = ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(40, 32)),
      maximumSize: WidgetStatePropertyAll(Size(40, 32)),
      padding: WidgetStatePropertyAll(EdgeInsets.zero),
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );
    return Container(
      height: 32,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: '重新加载',
            style: style,
            iconSize: 18,
            onPressed: onReload,
            icon: const Icon(Icons.refresh_rounded),
          ),
          Container(width: 1, height: 16, color: colors.outlineVariant),
          IconButton(
            tooltip: '关闭',
            style: style,
            iconSize: 18,
            onPressed: onClose,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}
