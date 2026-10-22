import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../hybrid_web_view.dart';
import 'paint_scheme.dart';

/// 3D pictures of single parts in their paint (the cart's), rendered by
/// [PartThumbnailRenderer] and kept for the session.
class PartThumbnails extends ChangeNotifier {
  PartThumbnails._();

  static final shared = PartThumbnails._();

  final _images = <String, Uint8List>{};

  /// Also the id the page answers with, so no `:` in it.
  static String keyOf(PaintPart part, PartPaint paint) =>
      '${part.name}_${colorToHex(paint.color).substring(1)}_${paint.finish.name}';

  Uint8List? of(PaintPart part, PartPaint paint) => _images[keyOf(part, paint)];

  void _put(String key, Uint8List png) {
    _images[key] = png;
    notifyListeners();
  }
}

/// Renders the missing [PartThumbnails] of [items] while it is in the tree,
/// in an invisible 1×1 WebView (`web_viewer/src/parts.js`).
class PartThumbnailRenderer extends StatefulWidget {
  const PartThumbnailRenderer({super.key, required this.items});

  final List<(PaintPart, PartPaint)> items;

  @override
  State<PartThumbnailRenderer> createState() => _PartThumbnailRendererState();
}

class _PartThumbnailRendererState extends State<PartThumbnailRenderer> {
  // Served over loopback HTTP, like the robot model viewer.
  static const _files = {
    '/parts.html': ('assets/viewer/parts.html', 'text/html; charset=utf-8'),
    '/parts.js': ('assets/viewer/parts.js', 'text/javascript'),
    '/sesame_robot.glb': (
      'assets/models/sesame_robot.glb',
      'model/gltf-binary',
    ),
  };

  final _thumbs = PartThumbnails.shared;
  HttpServer? _server;
  WebViewController? _controller;
  bool _ready = false;
  final _asked = <String>{};

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_serve);
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0x00000000))
      ..addJavaScriptChannel('SesameParts', onMessageReceived: _onMessage);
    await controller.loadRequest(
      Uri.parse('http://127.0.0.1:${server.port}/parts.html'),
    );
    if (!mounted) {
      await server.close(force: true);
      return;
    }
    setState(() {
      _server = server;
      _controller = controller;
    });
    // In case the page was ready first.
    _request();
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    final file = _files[request.uri.path];
    if (file == null) {
      response.statusCode = HttpStatus.notFound;
    } else {
      final data = await rootBundle.load(file.$1);
      response.headers.set(HttpHeaders.contentTypeHeader, file.$2);
      response.add(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    }
    await response.close();
  }

  void _onMessage(JavaScriptMessage message) {
    final text = message.message;
    if (text == 'ready') {
      _ready = true;
      _request();
    } else if (text.startsWith('thumb:')) {
      final rest = text.substring(6);
      final colon = rest.indexOf(':');
      final comma = rest.indexOf(',');
      if (colon < 0 || comma < 0) return;
      try {
        _thumbs._put(
          rest.substring(0, colon),
          base64Decode(rest.substring(comma + 1)),
        );
      } on FormatException catch (error) {
        debugPrint('Part thumbnail: $error');
      }
    } else if (text.startsWith('error:')) {
      debugPrint('Part thumbnails: ${text.substring(6)}');
    }
  }

  void _request() {
    final controller = _controller;
    if (!_ready || controller == null) return;
    final missing = [
      for (final (part, paint) in widget.items)
        if (_thumbs.of(part, paint) == null &&
            _asked.add(PartThumbnails.keyOf(part, paint)))
          {
            'id': PartThumbnails.keyOf(part, paint),
            'part': part.name,
            ...paint.toJson(),
          },
    ];
    if (missing.isEmpty) return;
    controller
        .runJavaScript('window.parts.render(${jsonEncode(missing)})')
        .catchError((Object error) => debugPrint('Part thumbnails: $error'));
  }

  @override
  void didUpdateWidget(PartThumbnailRenderer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _request();
  }

  @override
  void dispose() {
    _server?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    return IgnorePointer(
      child: SizedBox.square(
        dimension: 1,
        child: controller == null
            ? null
            : HybridWebView(controller: controller),
      ),
    );
  }
}
