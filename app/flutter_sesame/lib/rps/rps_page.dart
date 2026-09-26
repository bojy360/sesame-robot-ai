import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ble/ble_robot_controller.dart';
import 'gesture_recognizer.dart';
import 'rps_game.dart';

enum _Phase { idle, countdown, capture, result }

/// Rock-paper-scissors against the robot: the front camera recognizes the
/// player's hand with MediaPipe, the robot's hand is drawn at random before
/// the countdown, and the robot reacts to the outcome over Bluetooth.
class RpsPage extends StatefulWidget {
  const RpsPage({super.key, required this.ble});

  final BleRobotController ble;

  @override
  State<RpsPage> createState() => _RpsPageState();
}

class _RpsPageState extends State<RpsPage> with WidgetsBindingObserver {
  static const _minScore = 0.6;
  static const _beat = Duration(milliseconds: 700);
  static const _captureWindow = Duration(milliseconds: 1500);

  /// How long the robot's hand stays on its screen before it reacts.
  static const _revealHold = Duration(milliseconds: 2500);

  final _recognizer = HandGestureRecognizer();
  final _stabilizer = HandStabilizer();
  final _random = Random.secure();

  CameraController? _camera;
  bool _recognizerReady = false;
  bool _busy = false;
  String? _error;

  RpsHand? _liveHand;
  double _liveScore = 0;

  _Phase _phase = _Phase.idle;
  int _round = 0;
  String _countdown = '';
  Timer? _captureTimer;
  RpsHand? _robotHand;
  RpsHand? _playerHand;
  RpsOutcome? _outcome;

  /// Whether the robot's hand went to its own screen; without Bluetooth the
  /// phone shows it instead.
  bool _handOnRobot = false;
  int _playerScore = 0;
  int _robotScore = 0;

  BleRobotController get _ble => widget.ble;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _captureTimer?.cancel();
    _round++;
    _camera?.dispose();
    _camera = null;
    _recognizer.close().ignore();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_recognizerReady) return;
    if (state == AppLifecycleState.inactive) {
      _stopCamera();
    } else if (state == AppLifecycleState.resumed && _camera == null) {
      _startCamera();
    }
  }

  Future<void> _init() async {
    try {
      await _recognizer.open();
      _recognizerReady = true;
    } catch (error) {
      if (mounted) setState(() => _error = '手势模型加载失败：${_describe(error)}');
      return;
    }
    if (mounted) await _startCamera();
  }

  Future<void> _startCamera() async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) throw StateError('没有可用的相机');
      final front = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );
      final controller = CameraController(
        front,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: HandGestureRecognizer.imageFormat,
      );
      _camera = controller;
      await controller.initialize();
      if (!mounted || _camera != controller) {
        await controller.dispose();
        return;
      }
      await controller.startImageStream(_onFrame);
      setState(() => _error = null);
    } on CameraException catch (error) {
      _camera = null;
      if (!mounted) return;
      setState(
        () => _error = error.code.contains('AccessDenied')
            ? '没有相机权限，请在系统设置中允许 Sesame 控制器使用相机'
            : '相机启动失败：${error.description ?? error.code}',
      );
    } catch (error) {
      _camera = null;
      if (mounted) setState(() => _error = '相机启动失败：${_describe(error)}');
    }
  }

  void _stopCamera() {
    final controller = _camera;
    _camera = null;
    controller?.dispose();
    if (mounted) setState(() => _liveHand = null);
  }

  /// Clockwise rotation that makes a frame upright. iOS frames already come
  /// in the capture orientation; Android frames are in sensor orientation.
  int _rotation(CameraController controller) {
    if (Platform.isIOS) return 0;
    final device = switch (controller.value.deviceOrientation) {
      DeviceOrientation.portraitUp => 0,
      DeviceOrientation.landscapeLeft => 90,
      DeviceOrientation.portraitDown => 180,
      DeviceOrientation.landscapeRight => 270,
    };
    final sensor = controller.description.sensorOrientation;
    return controller.description.lensDirection == CameraLensDirection.front
        ? (sensor + device) % 360
        : (sensor - device + 360) % 360;
  }

  /// Recognizes one frame at a time; frames arriving meanwhile are dropped.
  Future<void> _onFrame(CameraImage image) async {
    final controller = _camera;
    if (_busy || controller == null) return;
    _busy = true;
    try {
      final result = await _recognizer.recognize(image, _rotation(controller));
      if (!mounted) return;
      final hand = result != null && result.score >= _minScore
          ? RpsHand.fromGesture(result.category)
          : null;
      setState(() {
        _liveHand = hand;
        _liveScore = hand == null ? 0 : result!.score;
      });
      if (_phase == _Phase.capture) {
        final stable = _stabilizer.add(hand);
        if (stable != null) _finishRound(stable);
      }
    } catch (error) {
      debugPrint('gesture recognition failed: $error');
    } finally {
      _busy = false;
    }
  }

  /// "石头、剪刀、布！": the robot's hand is fixed before the countdown, and
  /// the player's hand is read only after "布！".
  Future<void> _startRound() async {
    final round = ++_round;
    _captureTimer?.cancel();
    setState(() {
      _robotHand = RpsHand.random(_random);
      _playerHand = null;
      _outcome = null;
      _phase = _Phase.countdown;
    });
    _sendRobot(face: 'thinking');
    for (final word in const ['石头', '剪刀']) {
      setState(() => _countdown = word);
      await Future<void>.delayed(_beat);
      if (!mounted || round != _round) return;
    }
    _stabilizer.reset();
    setState(() {
      _countdown = '布！';
      _phase = _Phase.capture;
    });
    _captureTimer = Timer(_captureWindow, () {
      if (mounted && round == _round && _phase == _Phase.capture) {
        _finishRound(null);
      }
    });
  }

  void _finishRound(RpsHand? player) {
    _captureTimer?.cancel();
    final robot = _robotHand!;
    final outcome = player == null ? null : RpsOutcome.judge(player, robot);
    setState(() {
      _phase = _Phase.result;
      _playerHand = player;
      _outcome = outcome;
      _handOnRobot = _ble.connected;
      if (outcome == RpsOutcome.playerWins) _playerScore++;
      if (outcome == RpsOutcome.robotWins) _robotScore++;
    });
    if (outcome == null) {
      _sendRobot(face: 'confused');
    } else {
      _revealOnRobot(robot, outcome, _round);
    }
  }

  /// The robot shows its hand on its screen at the moment the player's hand
  /// is read, holds it, then reacts to the outcome with a motion. A new round
  /// cancels the pending reaction.
  Future<void> _revealOnRobot(
    RpsHand robot,
    RpsOutcome outcome,
    int round,
  ) async {
    if (!await _sendRobot(face: robot.face)) return;
    await Future<void>.delayed(_revealHold);
    if (!mounted || round != _round) return;
    final reaction = robotReaction(outcome);
    await _sendRobot(command: reaction.command, face: reaction.face);
  }

  /// Robot reactions are optional: the game also works without Bluetooth.
  Future<bool> _sendRobot({String? command, required String face}) async {
    if (!_ble.connected) return false;
    try {
      await _ble.control(command: command, face: face);
      return true;
    } catch (error) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('机器人没有响应：${_describe(error)}')));
      return false;
    }
  }

  static String _describe(Object error) => switch (error) {
    StateError(:final message) => message,
    PlatformException(:final message, :final code) => message ?? code,
    _ => '$error',
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final playing = _phase == _Phase.countdown || _phase == _Phase.capture;
    return Scaffold(
      appBar: AppBar(
        title: const Text('石头剪刀布'),
        centerTitle: true,
        actions: [
          ListenableBuilder(
            listenable: _ble,
            builder: (context, _) => Padding(
              padding: const EdgeInsets.only(right: 16),
              child: Icon(
                _ble.connected ? Icons.smart_toy : Icons.smart_toy_outlined,
                color: _ble.connected
                    ? Colors.greenAccent
                    : theme.colorScheme.outline,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _buildCamera(theme)),
              const SizedBox(height: 16),
              _buildHands(theme),
              const SizedBox(height: 8),
              Text(
                _resultText,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(
                '你 $_playerScore : $_robotScore 机器人',
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
              ListenableBuilder(
                listenable: _ble,
                builder: (context, _) => _ble.connected
                    ? const SizedBox(height: 16)
                    : Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          '未连接机器人，只在手机上显示结果',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.outline,
                          ),
                        ),
                      ),
              ),
              FilledButton.icon(
                onPressed: playing || _camera == null ? null : _startRound,
                icon: const Icon(Icons.back_hand),
                label: Text(_phase == _Phase.idle ? '开始' : '再来一局'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(52),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String get _resultText => switch (_phase) {
    _Phase.idle => '点「开始」，听到「布！」时出手',
    _Phase.countdown || _Phase.capture => '',
    _Phase.result => _outcome?.label ?? '没看清你的手势，再来一次',
  };

  Widget _buildCamera(ThemeData theme) {
    final controller = _camera;
    final Widget preview;
    if (_error != null) {
      preview = Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!, textAlign: TextAlign.center),
        ),
      );
    } else if (controller == null || !controller.value.isInitialized) {
      preview = const Center(child: CircularProgressIndicator());
    } else {
      preview = Center(child: CameraPreview(controller));
    }
    final live = _liveHand;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            preview,
            if (controller != null && _error == null)
              Positioned(
                left: 12,
                top: 12,
                child: Chip(
                  label: Text(
                    live == null
                        ? '没看到手势'
                        : '${live.emoji} ${live.label} ${(_liveScore * 100).round()}%',
                  ),
                ),
              ),
            if (_phase == _Phase.countdown || _phase == _Phase.capture)
              Center(
                child: Text(
                  _countdown,
                  style: theme.textTheme.displayLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    shadows: const [Shadow(blurRadius: 12)],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHands(ThemeData theme) {
    final revealed = _phase == _Phase.result;
    Widget side(String who, String emoji, {String? note}) => Expanded(
      child: Column(
        children: [
          Text(emoji, style: const TextStyle(fontSize: 56)),
          Text(
            note == null ? who : '$who · $note',
            style: theme.textTheme.labelLarge,
          ),
        ],
      ),
    );
    return Row(
      children: [
        side('你', revealed ? (_playerHand?.emoji ?? '❔') : '❔'),
        Text('VS', style: theme.textTheme.titleLarge),
        if (revealed && _handOnRobot)
          side('机器人', '🤖', note: '看机器人屏幕')
        else
          side('机器人', revealed ? _robotHand!.emoji : '❔'),
      ],
    );
  }
}
