import 'dart:async';
import 'dart:convert';
import 'dart:io' hide BytesBuilder;
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../hybrid_web_view.dart';
import '../house/house_scan.dart';
import 'object_labels.dart';
import 'scan_history.dart';
import 'vision_engine.dart';

/// How [VisionWorldView] looks at the world.
enum WorldViewMode {
  /// Free orbit around the table, with the robot at the camera's pose.
  orbit,

  /// Through the camera: what the robot sees, rebuilt in 3D.
  firstPerson,
}

/// Feeds [VisionWorldView]. Keeps every point sent so far, so a viewer that
/// (re)connects gets the whole world.
class VisionWorldController {
  WebSocket? _socket;
  bool _frozen = false;
  int _captureSerial = 0;
  final _captures = <int, ({int count, Completer<List<ScanView>> done})>{};

  void freeze() => _frozen = true;
  void resume() => _frozen = false;
  final _points = BytesBuilder(copy: false);
  List<MapMarker> _map = const [];
  List<Map<String, Object?>> _objects = const [];
  double _markerSize = VisionEngine.defaultMarkerSize;
  WorldViewMode _mode = WorldViewMode.orbit;
  String? _lastState;

  /// Key-frame surfaces for a reconnecting viewer, newest last; the viewer
  /// keeps as many (`MAX_SURFACES` in `world.js`).
  final _surfaces = <Uint8List>[];
  static const _maxSurfaces = 40;

  // Binary message types (first byte).
  static const _pointsType = 1;
  static const _surfaceType = 2;
  static const _replacePointsType = 3;

  void update(VisionResult result, {required double markerSize}) {
    if (_frozen) return;
    _markerSize = markerSize;
    _objects = [
      for (final o in result.objects)
        {
          'label': objectLabelZh(o.label),
          'position': o.position,
          'size': o.size,
        },
    ];
    final map = result.map;
    if (map != null) _map = map;
    if (result.replacePoints) {
      _points.clear();
      _surfaces.clear();
    }
    if (result.points.isNotEmpty || result.replacePoints) {
      _points.add(result.points);
      _socket?.add(
        _typed(
          result.replacePoints ? _replacePointsType : _pointsType,
          result.points,
        ),
      );
    }
    final surface = result.surface;
    if (surface != null) {
      final message = _surfaceMessage(surface);
      _surfaces.add(message);
      if (_surfaces.length > _maxSurfaces) _surfaces.removeAt(0);
      _socket?.add(message);
    }
    _send({
      'type': 'state',
      'pose': result.pose,
      'body': result.body,
      'intrinsics': result.intrinsics,
      'size': [result.imageSize.width, result.imageSize.height],
      'markerSize': markerSize,
      if (map != null) 'map': _mapJson(),
      'objects': [
        for (final o in result.objects)
          {
            'id': o.id,
            'label': objectLabelZh(o.label),
            'position': o.position,
            'size': o.size,
          },
      ],
    }, state: true);
  }

  bool _fitOnAttach = false;

  PointCloudSnapshot exportPoints() => PointCloudSnapshot(_points.toBytes(), {
    ...?_lastState == null
        ? null
        : jsonDecode(_lastState!) as Map<String, dynamic>,
    'type': 'state',
    'markerSize': _markerSize,
    'map': _mapJson(),
  });

  void restore(PointCloudSnapshot snapshot) {
    reset();
    _points.add(snapshot.points);
    _objects = [
      for (final object in snapshot.state['objects'] as List? ?? const [])
        if (object is Map) Map<String, Object?>.from(object),
    ];
    _lastState = jsonEncode(snapshot.state);
    _fitOnAttach = true;
    final socket = _socket;
    if (socket != null) _attach(socket);
  }

  void fit() => _send({'type': 'fit'});

  Future<HouseScan> snapshot() {
    final bytes = _points.toBytes();
    final objects = _objects;
    return Isolate.run(() => HouseScan.fromPoints(bytes, objects: objects));
  }

  Future<List<ScanView>> captureEvidence(HouseScan scan) async {
    if (_socket?.readyState != WebSocket.open) throw StateError('点云预览未就绪');
    final id = ++_captureSerial;
    final done = Completer<List<ScanView>>();
    _captures[id] = (count: scan.pointCount, done: done);
    _send({
      'type': 'capture',
      'id': id,
      'pointCount': scan.pointCount,
      'regions': scan.regions.map((r) => r.toJson()).toList(),
    });
    try {
      return await done.future.timeout(
        const Duration(seconds: 15),
        onTimeout: () => throw StateError('点云成像超时，请重试'),
      );
    } finally {
      _captures.remove(id);
    }
  }

  void _receive(WebSocket socket, Object? message) {
    if (message == 'ready') {
      _attach(socket);
      return;
    }
    if (socket != _socket || message is! String || message.length > 8000000) {
      return;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(message);
    } catch (_) {
      return;
    }
    if (decoded is! Map || decoded['type'] != 'capture') return;
    final request = _captures[decoded['id']];
    if (request == null || request.done.isCompleted) return;
    try {
      if (decoded['error'] != null || decoded['pointCount'] != request.count) {
        throw StateError('点云视图与扫描不一致，请重试');
      }
      final raw = decoded['views'];
      if (raw is! List || raw.length != 3) throw StateError('点云多视图不完整');
      final views = <ScanView>[];
      for (final view in raw) {
        if (view is! Map ||
            view['label'] is! String ||
            view['jpeg'] is! String ||
            (view['jpeg'] as String).length > 2000000) {
          throw StateError('点云成像无效');
        }
        final jpeg = base64Decode(view['jpeg'] as String);
        if (jpeg.length < 100 || jpeg[0] != 0xff || jpeg[1] != 0xd8) {
          throw StateError('点云成像无效');
        }
        views.add(ScanView(view['label'] as String, view['jpeg'] as String));
      }
      request.done.complete(views);
    } catch (error, stack) {
      request.done.completeError(error, stack);
    }
  }

  void _cancelCaptures() {
    for (final request in _captures.values) {
      if (!request.done.isCompleted) {
        request.done.completeError(StateError('点云预览已断开'));
      }
    }
  }

  void reset() {
    _cancelCaptures();
    _objects = const [];
    _points.clear();
    _surfaces.clear();
    _map = const [];
    _lastState = null;
    _send({'type': 'reset'});
  }

  void setMode(WorldViewMode mode) {
    _mode = mode;
    _send({'type': 'view', 'mode': mode.name});
  }

  static Uint8List _typed(int type, Uint8List payload) =>
      (BytesBuilder(copy: false)
            ..addByte(type)
            ..add(payload))
          .takeBytes();

  /// Type byte, uint32 header length, JSON header, depth grid, JPEG.
  static Uint8List _surfaceMessage(DepthSurface surface) {
    final header = utf8.encode(
      jsonEncode({
        'pose': surface.pose,
        'intrinsics': surface.intrinsics,
        'width': surface.width,
        'height': surface.height,
        'step': surface.step,
        'columns': surface.columns,
        'rows': surface.rows,
        'depthBytes': surface.depth.length,
      }),
    );
    final length = ByteData(4)..setUint32(0, header.length, Endian.little);
    return (BytesBuilder(copy: false)
          ..addByte(_surfaceType)
          ..add(length.buffer.asUint8List())
          ..add(header)
          ..add(surface.depth)
          ..add(surface.image))
        .takeBytes();
  }

  List<Map<String, Object>> _mapJson() => [
    for (final m in _map) {'id': m.id, 'pose': m.pose},
  ];

  void _send(Map<String, Object?> message, {bool state = false}) {
    final text = jsonEncode(message);
    if (state) _lastState = text;
    _socket?.add(text);
  }

  /// Replays the world to a newly connected viewer.
  void _attach(WebSocket socket) {
    if (_socket != socket) _socket?.close();
    _socket = socket;
    socket.add(jsonEncode({'type': 'reset'}));
    socket.add(jsonEncode({'type': 'view', 'mode': _mode.name}));
    socket.add(
      jsonEncode({
        'type': 'state',
        'markerSize': _markerSize,
        'map': _mapJson(),
        'pose': null,
        'objects': const [],
      }),
    );
    final points = _points.toBytes();
    if (points.isNotEmpty) socket.add(_typed(_pointsType, points));
    _surfaces.forEach(socket.add);
    final last = _lastState;
    if (last != null) socket.add(last);
    if (_fitOnAttach) socket.add(jsonEncode({'type': 'fit'}));
  }

  void _detach(WebSocket socket) {
    if (_socket == socket) {
      _socket = null;
      _cancelCaptures();
    }
  }
}

/// 3D world rebuilt from the camera: table grid, markers, point cloud,
/// objects, and the robot at the camera's pose. Rendered by the bundled
/// three.js world viewer (`web_viewer/src/world.js`); data streams over a
/// loopback WebSocket.
class VisionWorldView extends StatefulWidget {
  const VisionWorldView({super.key, required this.controller});

  final VisionWorldController controller;

  @override
  State<VisionWorldView> createState() => _VisionWorldViewState();
}

class _VisionWorldViewState extends State<VisionWorldView> {
  static const _files = {
    '/world.html': ('assets/viewer/world.html', 'text/html; charset=utf-8'),
    '/world.js': ('assets/viewer/world.js', 'text/javascript'),
    '/sesame_robot.glb': (
      'assets/models/sesame_robot.glb',
      'model/gltf-binary',
    ),
  };

  HttpServer? _server;
  WebViewController? _webView;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_serve);
    final webView = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent);
    await webView.loadRequest(
      Uri.parse('http://127.0.0.1:${server.port}/world.html'),
    );
    if (!mounted) {
      await server.close(force: true);
      return;
    }
    setState(() {
      _server = server;
      _webView = webView;
    });
  }

  Future<void> _serve(HttpRequest request) async {
    if (request.uri.path == '/ws' &&
        WebSocketTransformer.isUpgradeRequest(request)) {
      final socket = await WebSocketTransformer.upgrade(request);
      final controller = widget.controller;
      socket.listen(
        (message) => controller._receive(socket, message),
        onDone: () => controller._detach(socket),
        onError: (Object error) => controller._detach(socket),
        cancelOnError: true,
      );
      return;
    }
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

  @override
  void dispose() {
    widget.controller._socket?.close();
    _server?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final webView = _webView;
    if (webView == null) {
      return const Center(child: CircularProgressIndicator());
    }
    return HybridWebView(controller: webView);
  }
}
