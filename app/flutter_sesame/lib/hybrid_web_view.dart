import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_android/webview_flutter_android.dart';

/// [WebViewWidget] that owns its drags (orbiting the three.js scene) and, on
/// Android, is displayed with Hybrid Composition.
///
/// The default texture-layer mode draws the WebView into a Flutter
/// ImageReader surface; with Impeller (Vulkan) on Adreno that leaks about one
/// sync-fence file descriptor per WebView frame, so a continuously animating
/// scene exhausts the process's fds within ~15 minutes and the WebView GPU
/// thread aborts ("Too many open files", then SIGTRAP in Chrome_InProcGpu).
class HybridWebView extends StatelessWidget {
  const HybridWebView({super.key, required this.controller});

  final WebViewController controller;

  static final _gestures = {
    Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
  };

  @override
  Widget build(BuildContext context) {
    final platform = controller.platform;
    if (platform is AndroidWebViewController) {
      return WebViewWidget.fromPlatformCreationParams(
        params: AndroidWebViewWidgetCreationParams(
          controller: platform,
          gestureRecognizers: _gestures,
          displayWithHybridComposition: true,
        ),
      );
    }
    return WebViewWidget(controller: controller, gestureRecognizers: _gestures);
  }
}
