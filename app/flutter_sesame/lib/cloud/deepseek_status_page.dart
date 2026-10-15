import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../hybrid_web_view.dart';
import '../ui/ui.dart';

/// DeepSeek's official status page, for telling a DeepSeek outage from a
/// problem on this side. Only deepseek.com pages open inside.
class DeepSeekStatusPage extends StatefulWidget {
  const DeepSeekStatusPage({super.key});

  static final url = Uri.parse('https://status.deepseek.com/');

  @override
  State<DeepSeekStatusPage> createState() => _DeepSeekStatusPageState();
}

class _DeepSeekStatusPageState extends State<DeepSeekStatusPage> {
  late final WebViewController _controller;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (_) => _update(loading: true),
          onPageFinished: (_) => _update(loading: false),
          onWebResourceError: (error) {
            if (error.isForMainFrame ?? true) {
              _update(loading: false, error: '加载失败：${error.description}');
            }
          },
          onNavigationRequest: (request) {
            final host = Uri.tryParse(request.url)?.host ?? '';
            return host == 'deepseek.com' || host.endsWith('.deepseek.com')
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
        ),
      )
      ..loadRequest(DeepSeekStatusPage.url);
  }

  void _update({required bool loading, String? error}) {
    if (!mounted) return;
    setState(() {
      _loading = loading;
      if (loading) {
        _error = null;
      } else if (error != null) {
        _error = error;
      }
    });
  }

  void _reload() {
    _update(loading: true);
    _controller.loadRequest(DeepSeekStatusPage.url);
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('服务状态'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: _loading ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
        bottom: _loading
            ? const PreferredSize(
                preferredSize: Size.fromHeight(4),
                child: LinearProgressIndicator(),
              )
            : null,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (error != null)
            ErrorBanner(error, actionLabel: '重试', onAction: _reload),
          Expanded(child: HybridWebView(controller: _controller)),
        ],
      ),
    );
  }
}
