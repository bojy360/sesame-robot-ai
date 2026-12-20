import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'hybrid_web_view.dart';
import 'house/robot_house.dart';
import 'paint/paint_scheme.dart';

/// Articulated 3D robot rendered by the bundled three.js viewer
/// (`web_viewer/`, built into `assets/viewer/`).
///
/// [jointAngles] are firmware logical angles (0-180) keyed by joint name; the
/// model moves toward them at SG90 speed. [servoStates] colors servos
/// (`ok`, `fault`, `testing`). [face] is shown on the model's simulated OLED
/// (firmware face name; `null` shows the idle face). [brain] is the state of
/// the neuron brain floating above the robot (`off`, `loading`, `idle`,
/// `thinking`, `speaking`, `drawing`), and [thought] is typed out in a bubble
/// over its head whenever [thoughtSerial] changes, except while drawing.
///
/// The model wears [paint], or the saved [PaintStore] scheme when null. In a
/// [paintMode] the brain is hidden; taps on the model pick parts
/// ([onPartTap]) or, for decals, pick one ([onDecalTap], null for a miss)
/// or a spot to stick a new one ([onDecalPlace], the viewer's
/// `{mesh, p, n}`). [highlight] flashes a part whenever [highlightSerial]
/// changes; [selectedDecal] breathes.
///
/// [explode] spreads the parts apart in the stand pose for repairs; taps then
/// pick a part ([onPieceTap], e.g. `servo:L1`, see [pieceLabel]).
///
/// [spin] keeps the model turning for demos; a tap pauses it, and a drag
/// turns it off ([onSpinOff]).
class RobotModelView extends StatefulWidget {
  const RobotModelView({
    super.key,
    required this.jointAngles,
    this.servoStates = const {},
    this.onServoTap,
    this.face,
    this.onScreenTap,
    this.active = true,
    this.brain = 'off',
    this.urge = 0,
    this.thought,
    this.thoughtSerial = 0,
    this.onBrainTap,
    this.onBrainLongPress,
    this.onThoughtDone,
    this.house,
    this.onHouseTap,
    this.paint,
    this.paintMode = PaintMode.off,
    this.onPartTap,
    this.onDecalTap,
    this.onDecalPlace,
    this.selectedDecal,
    this.highlight,
    this.highlightSerial = 0,
    this.explode = false,
    this.spin = false,
    this.onPieceTap,
    this.onSpinOff,
  });

  final Map<String, num> jointAngles;
  final Map<String, String> servoStates;
  final ValueChanged<String>? onServoTap;
  final String? face;

  /// Called when the simulated OLED screen is tapped.
  final VoidCallback? onScreenTap;

  /// Rendering pauses while false, e.g. when the view's tab is hidden.
  final bool active;

  final String brain;

  /// Urge to think (0–1+); quickens the idle brain's sparks.
  final double urge;
  final String? thought;
  final int thoughtSerial;
  final VoidCallback? onBrainTap;
  final VoidCallback? onBrainLongPress;

  /// The thought bubble finished and faded.
  final VoidCallback? onThoughtDone;
  final RobotHouse? house;
  final ValueChanged<String>? onHouseTap;

  final PaintScheme? paint;
  final PaintMode paintMode;
  final ValueChanged<PaintPart>? onPartTap;
  final ValueChanged<String?>? onDecalTap;
  final ValueChanged<Map<String, dynamic>>? onDecalPlace;
  final String? selectedDecal;
  final PaintPart? highlight;
  final int highlightSerial;
  final bool explode;
  final bool spin;
  final ValueChanged<String>? onPieceTap;
  final VoidCallback? onSpinOff;

  @override
  State<RobotModelView> createState() => _RobotModelViewState();
}

class _RobotModelViewState extends State<RobotModelView> {
  // Served over loopback HTTP because WebViews block module/fetch access to
  // bundled files on Android.
  static const _files = {
    '/index.html': ('assets/viewer/index.html', 'text/html; charset=utf-8'),
    '/viewer.js': ('assets/viewer/viewer.js', 'text/javascript'),
    '/faces.json': ('assets/viewer/faces.json', 'application/json'),
    '/sesame_robot.glb': (
      'assets/models/sesame_robot.glb',
      'model/gltf-binary',
    ),
    '/sesame_robot_gimbal.glb': (
      'assets/models/sesame_robot_gimbal.glb',
      'model/gltf-binary',
    ),
  };

  HttpServer? _server;
  WebViewController? _controller;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    PaintStore.shared.addListener(_onStoredPaint);
    PaintStore.shared.load();
    _start();
  }

  void _onStoredPaint() {
    if (widget.paint == null) _pushPaint();
  }

  Future<void> _start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_serve);
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..addJavaScriptChannel('SesameViewer', onMessageReceived: _onMessage);
    await controller.loadRequest(
      Uri.parse('http://127.0.0.1:${server.port}/index.html'),
    );
    if (!mounted) {
      await server.close(force: true);
      return;
    }
    setState(() {
      _server = server;
      _controller = controller;
    });
  }

  Future<void> _serve(HttpRequest request) async {
    final response = request.response;
    final file =
        _files[request.uri.path == '/' ? '/index.html' : request.uri.path];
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
      _pushAngles(instant: true);
      _pushStates();
      _pushFace();
      _pushActive();
      _pushBrain();
      _pushUrge();
      _pushPaint();
      _pushPaintMode();
      _pushSelectedDecal();
      _pushHouse();
      _pushExplode();
      _pushSpin();
    } else if (text.startsWith('home:')) {
      widget.onHouseTap?.call(text.substring(5));
    } else if (text == 'tap:brain') {
      widget.onBrainTap?.call();
    } else if (text == 'longpress:brain') {
      widget.onBrainLongPress?.call();
    } else if (text == 'thought:done') {
      widget.onThoughtDone?.call();
    } else if (text == 'spin:off') {
      widget.onSpinOff?.call();
    } else if (text == 'tap:screen') {
      widget.onScreenTap?.call();
    } else if (text.startsWith('piece:')) {
      widget.onPieceTap?.call(text.substring(6));
    } else if (text.startsWith('part:')) {
      final part = PaintPart.byName(text.substring(5));
      if (part != null) widget.onPartTap?.call(part);
    } else if (text.startsWith('decal:')) {
      final id = text.substring(6);
      widget.onDecalTap?.call(id.isEmpty ? null : id);
    } else if (text.startsWith('place:')) {
      final spot = jsonDecode(text.substring(6));
      if (spot is Map<String, dynamic>) widget.onDecalPlace?.call(spot);
    } else if (text.startsWith('tap:')) {
      widget.onServoTap?.call(text.substring(4));
    } else if (text.startsWith('error:')) {
      debugPrint('Robot model viewer: $text');
    }
  }

  void _run(String script) {
    if (!_ready) return;
    _controller?.runJavaScript(script).catchError((_) {});
  }

  void _pushHouse() =>
      _run('window.sesame.setHome(${jsonEncode(widget.house?.toJson())})');

  void _pushExplode() => _run('window.sesame.setExplode(${widget.explode})');

  void _pushSpin() => _run('window.sesame.setSpin(${widget.spin})');

  void _pushAngles({bool instant = false}) => _run(
    'window.sesame.setJointAngles(${jsonEncode(widget.jointAngles)}, $instant)',
  );

  void _pushActive() => _run('window.sesame.setActive(${widget.active})');

  void _pushStates() =>
      _run('window.sesame.setServoStates(${jsonEncode(widget.servoStates)})');

  void _pushFace() => _run('window.sesame.setFace(${jsonEncode(widget.face)})');

  void _pushBrain() =>
      _run('window.sesame.setBrain(${jsonEncode(widget.brain)})');

  void _pushUrge() =>
      _run('window.sesame.setUrge(${widget.urge.toStringAsFixed(2)})');

  void _pushThought() =>
      _run('window.sesame.showThought(${jsonEncode(widget.thought)}, null)');

  void _pushPaint() => _run(
    'window.sesame.setPaint(${jsonEncode((widget.paint ?? PaintStore.shared.value).toViewerJson())})',
  );

  void _pushPaintMode() =>
      _run('window.sesame.setPaintMode(${jsonEncode(widget.paintMode.name)})');

  void _pushSelectedDecal() =>
      _run('window.sesame.selectDecal(${jsonEncode(widget.selectedDecal)})');

  void _pushHighlight() {
    final part = widget.highlight;
    if (part != null) _run('window.sesame.flashPart(${jsonEncode(part.name)})');
  }

  @override
  void didUpdateWidget(RobotModelView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!mapEquals(oldWidget.jointAngles, widget.jointAngles)) _pushAngles();
    if (!mapEquals(oldWidget.servoStates, widget.servoStates)) _pushStates();
    if (oldWidget.face != widget.face) _pushFace();
    if (oldWidget.active != widget.active) _pushActive();
    if (oldWidget.house != widget.house) _pushHouse();
    if (oldWidget.explode != widget.explode) _pushExplode();
    if (oldWidget.spin != widget.spin) _pushSpin();
    if (oldWidget.brain != widget.brain) _pushBrain();
    if (oldWidget.urge != widget.urge) _pushUrge();
    if (oldWidget.thoughtSerial != widget.thoughtSerial) _pushThought();
    if (oldWidget.paint != widget.paint) _pushPaint();
    if (oldWidget.paintMode != widget.paintMode) _pushPaintMode();
    if (oldWidget.highlightSerial != widget.highlightSerial) _pushHighlight();
    if (oldWidget.selectedDecal != widget.selectedDecal) _pushSelectedDecal();
  }

  @override
  void dispose() {
    PaintStore.shared.removeListener(_onStoredPaint);
    _server?.close(force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (controller == null) {
      return const Center(child: CircularProgressIndicator());
    }
    // Orbit drags belong to the model, not to surrounding scrollables.
    return HybridWebView(controller: controller);
  }
}

/// [RobotModelView] that follows the firmware's streamed joint angles while
/// Bluetooth is connected, and shows [fallbackAngles] otherwise (or for
/// joints whose output is disabled).
class LiveRobotModel extends StatelessWidget {
  const LiveRobotModel({
    super.key,
    required this.liveAngles,
    required this.fallbackAngles,
    this.servoStates = const {},
    this.onServoTap,
    this.face,
    this.onScreenTap,
    this.active = true,
    this.brain = 'off',
    this.urge = 0,
    this.thought,
    this.thoughtSerial = 0,
    this.onBrainTap,
    this.onBrainLongPress,
    this.onThoughtDone,
    this.house,
    this.onHouseTap,
    this.explode = false,
    this.spin = false,
    this.onPieceTap,
    this.onSpinOff,
  });

  final ValueListenable<Map<String, int>?> liveAngles;
  final Map<String, num> fallbackAngles;
  final Map<String, String> servoStates;
  final ValueChanged<String>? onServoTap;
  final String? face;
  final VoidCallback? onScreenTap;
  final bool active;
  final String brain;

  /// Urge to think (0–1+); quickens the idle brain's sparks.
  final double urge;
  final String? thought;
  final int thoughtSerial;
  final VoidCallback? onBrainTap;
  final VoidCallback? onBrainLongPress;
  final VoidCallback? onThoughtDone;
  final RobotHouse? house;
  final ValueChanged<String>? onHouseTap;
  final bool explode;
  final bool spin;
  final ValueChanged<String>? onPieceTap;
  final VoidCallback? onSpinOff;

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<Map<String, int>?>(
        valueListenable: liveAngles,
        builder: (context, live, _) => RobotModelView(
          jointAngles: {...fallbackAngles, ...?live},
          servoStates: servoStates,
          onServoTap: onServoTap,
          face: face,
          onScreenTap: onScreenTap,
          active: active,
          brain: brain,
          urge: urge,
          thought: thought,
          thoughtSerial: thoughtSerial,
          onBrainTap: onBrainTap,
          onBrainLongPress: onBrainLongPress,
          onThoughtDone: onThoughtDone,
          house: house,
          onHouseTap: onHouseTap,
          explode: explode,
          spin: spin,
          onPieceTap: onPieceTap,
          onSpinOff: onSpinOff,
        ),
      );
}

/// What taps on the model do while painting; [off] is the normal view.
enum PaintMode { off, parts, decals }

/// Chinese name of an exploded-view piece from [RobotModelView.onPieceTap].
String pieceLabel(String piece) {
  final [kind, joint] = piece.contains(':') ? piece.split(':') : [piece, ''];
  final name = const {
    'top': '顶盖',
    'oled': '屏幕',
    'frame': '内框架',
    'bottom': '底盖',
    'servo': '舵机',
    'thigh': '大腿',
    'shin': '小腿',
  }[kind];
  return [name ?? kind, joint].where((part) => part.isNotEmpty).join(' ');
}
