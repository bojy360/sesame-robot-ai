import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../ble/ble_robot_controller.dart';
import '../camera/camera_activity.dart';
import '../camera/camera_rotation.dart';
import '../brain/persona.dart';
import '../brain/shallow_brain.dart';
import '../cloud/deepseek.dart';
import '../cloud/deepseek_budget.dart';
import '../data/app_database.dart';
import '../memory/mind_store.dart';
import '../rps/gesture_recognizer.dart';
import 'scene_tracker.dart';
import 'vision_engine.dart';

/// The robot's eyes for the shallow brain. While enabled, and the robot is
/// connected and the brain awake, it takes a photo from the robot's camera
/// (`/capture`, so it never competes with the camera page's live stream)
/// about once a second (more often while someone is in front), analyses it
/// on the phone (`sesame/eyes`: objects, people, hand gesture, brightness,
/// change), and turns what it sees into events for the brain (see
/// [SceneTracker]).
///
/// Visual play and help:
/// - reflexes: gestures and arrivals change the robot's face at once (and,
///   when allowed, trigger a motion);
/// - a reminder after someone has sat in front for 45 minutes;
/// - "take a look": DeepSeek describes the current photo in the robot's
///   words (on request, or automatically for things not seen for a week,
///   within the DeepSeek budget).
class RobotEyes extends ChangeNotifier with WidgetsBindingObserver {
  RobotEyes({required this.ble, required this.brain, MindStore? store})
    : store = store ?? MindStore.shared;

  static const _channel = MethodChannel('sesame/eyes');

  final BleRobotController ble;
  final ShallowBrain brain;
  final MindStore store;
  final tracker = SceneTracker();
  final _db = AppDatabase.shared;

  bool enabled = false;

  /// Gestures and arrivals may move the robot, not just change its face.
  bool gestureMotions = false;

  /// Ask DeepSeek to look at things not seen for a week (budgeted).
  bool autoLook = false;

  /// What the eyes are doing, for the UI.
  String status = '关闭';
  Uint8List? frame;
  int framesSeen = 0;
  bool looking = false;
  String? lastLook;
  DateTime? lastLookAt;

  bool _foreground = true;
  bool _running = false;
  bool _modelsReady = false;
  String? _ip;
  DateTime? _lastMotionAt;
  DateTime? _lastAutoLookAt;

  bool get _shouldRun =>
      enabled && _foreground && ble.connected && brain.enabled;

  Future<void> init() async {
    WidgetsBinding.instance.addObserver(this);
    enabled = await _db.setting('vision_enabled') == '1';
    gestureMotions = await _db.setting('vision_motions') == '1';
    autoLook = await _db.setting('vision_auto_look') == '1';
    ble.addListener(_update);
    brain.addListener(_update);
    _update();
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    await _db.setSetting('vision_enabled', value ? '1' : '0');
    _update();
    notifyListeners();
  }

  Future<void> setGestureMotions(bool value) async {
    gestureMotions = value;
    await _db.setSetting('vision_motions', value ? '1' : '0');
    notifyListeners();
  }

  Future<void> setAutoLook(bool value) async {
    autoLook = value;
    await _db.setSetting('vision_auto_look', value ? '1' : '0');
    notifyListeners();
  }

  /// What the eyes see now, for the brain's prompt.
  String sense() {
    if (!enabled) return '眼睛（摄像头）：没打开';
    if (!_running || tracker.last == null) return '眼睛（摄像头）：暂时看不到（$status）';
    return '眼睛（摄像头）：${tracker.describe(DateTime.now())}';
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _update();
  }

  void _update() {
    if (_shouldRun && !_running) {
      _running = true;
      unawaited(_loop());
    } else if (!enabled) {
      _setStatus('关闭');
    } else if (!_running) {
      _setStatus(_pausedReason());
    }
  }

  void _setStatus(String value) {
    if (status == value) return;
    status = value;
    notifyListeners();
  }

  Future<void> _loop() async {
    var failures = 0;
    try {
      while (_shouldRun) {
        final started = DateTime.now();
        try {
          await _openModels();
          final ip = _ip ??= await _resolveIp();
          final jpeg = await _capture(ip);
          CameraActivity.shared.report(this, true);
          await CameraRotation.shared.load();
          final result = await _channel.invokeMapMethod<Object?, Object?>(
            'analyze',
            {'bytes': jpeg, 'rotation': CameraRotation.shared.degrees},
          );
          if (result == null) throw StateError('识别失败');
          // The upright picture, for the sheet and DeepSeek.
          frame = result['jpeg'] as Uint8List? ?? jpeg;
          framesSeen++;
          failures = 0;
          final observation = EyeObservation.fromMap(started, result);
          for (final event in tracker.add(observation)) {
            await _handle(event);
          }
          _setStatus('在看');
          notifyListeners();
        } catch (e) {
          CameraActivity.shared.report(this, false);
          failures++;
          _setStatus(_describe(e));
          // After repeated failures the robot's address may have changed.
          if (failures >= 3) _ip = null;
          await Future<void>.delayed(Duration(seconds: failures >= 3 ? 20 : 5));
          continue;
        }
        // Look more often while someone is there.
        final interval = tracker.personPresent
            ? const Duration(milliseconds: 700)
            : const Duration(milliseconds: 1500);
        final wait = interval - DateTime.now().difference(started);
        if (wait > Duration.zero) await Future<void>.delayed(wait);
      }
    } finally {
      CameraActivity.shared.report(this, false);
      _running = false;
      if (enabled) _setStatus(_pausedReason());
    }
  }

  String _pausedReason() => !ble.connected
      ? '等蓝牙连上'
      : !brain.enabled
      ? '等浅脑开启'
      : !_foreground
      ? 'App 在后台'
      : '暂停';

  Future<void> _openModels() async {
    if (_modelsReady) return;
    _setStatus('加载识别模型…');
    final detector = await rootBundle.load(VisionEngine.detectorModelAsset);
    final gestures = await rootBundle.load(HandGestureRecognizer.modelAsset);
    await _channel.invokeMethod<void>('init', {
      'detectorModel': detector.buffer.asUint8List(
        detector.offsetInBytes,
        detector.lengthInBytes,
      ),
      'gestureModel': gestures.buffer.asUint8List(
        gestures.offsetInBytes,
        gestures.lengthInBytes,
      ),
    });
    _modelsReady = true;
  }

  Future<String> _resolveIp() async {
    _setStatus('读取机器人地址…');
    if (!ble.supportsWifi) throw StateError('固件不支持读取网络状态');
    final status = await ble.refreshWifiStatus();
    return status.cameraHost ??
        (throw StateError(status.cameraUnavailableReason));
  }

  Future<Uint8List> _capture(String ip) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
    try {
      final request = await client.getUrl(
        Uri(scheme: 'http', host: ip, path: '/capture'),
      );
      final response = await request.close().timeout(
        const Duration(seconds: 6),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw StateError('拍照失败（${response.statusCode}）');
      }
      final builder = BytesBuilder(copy: false);
      await response.timeout(const Duration(seconds: 6)).forEach(builder.add);
      return builder.takeBytes();
    } finally {
      client.close(force: true);
    }
  }

  static String _describe(Object e) => switch (e) {
    StateError(:final message) => message,
    SocketException() || TimeoutException() => '连不上机器人摄像头',
    PlatformException(:final message) => '识别出错：$message',
    _ => '$e',
  };

  // --- Reactions -----------------------------------------------------------

  static const _gestureFaces = <String, String>{
    'Thumb_Up': 'happy',
    'Thumb_Down': 'sad',
    'Victory': 'excited',
    'ILoveYou': 'love',
    'Open_Palm': 'surprised',
    'Closed_Fist': 'confused',
    'Pointing_Up': 'thinking',
  };

  static const _gestureMotions = <String, String>{
    'Thumb_Up': 'cute',
    'Victory': 'dance',
    'ILoveYou': 'bow',
    'Pointing_Up': 'point',
    'Open_Palm': 'stop',
  };

  Future<void> _handle(SightEvent event) async {
    switch (event.kind) {
      case SightKind.personArrived:
        brain.note(
          EventKind.sight,
          event.text,
          social: -0.15,
          valence: 0.15,
          arousal: 0.2,
        );
        _reflex(face: 'happy', motion: 'wave');
      case SightKind.personLeft:
        brain.note(EventKind.sight, event.text, social: 0.05, valence: -0.05);
      case SightKind.longPresence:
        brain.note(EventKind.sight, event.text, arousal: 0.1);
        // A caring nudge: think about it now.
        brain.focus('${event.text}，该提醒主人起来活动一下');
      case SightKind.object:
        brain.note(EventKind.sight, event.text, curiosity: 0.2);
        if (autoLook && _novel(event.text)) {
          unawaited(
            look(automatic: true, reason: event.text).catchError((_) => null),
          );
        }
      case SightKind.objectGone:
        brain.note(EventKind.sight, event.text, curiosity: 0.05);
      case SightKind.gesture:
        final gesture = event.gesture!;
        brain.note(
          EventKind.sight,
          event.text,
          social: -0.1,
          valence: gesture == 'Thumb_Down' ? -0.15 : 0.15,
          arousal: 0.15,
        );
        _reflex(face: _gestureFaces[gesture], motion: _gestureMotions[gesture]);
        brain.focus(event.text);
      case SightKind.lightsOff:
        brain.note(EventKind.sight, event.text, arousal: -0.2);
        _reflex(face: 'sleepy');
      case SightKind.lightsOn:
        brain.note(EventKind.sight, event.text, arousal: 0.1);
      case SightKind.movement:
        brain.note(EventKind.sight, event.text, curiosity: 0.1, arousal: 0.1);
        _reflex(face: 'surprised');
    }
  }

  /// Seen before within a week? Then it is not worth a DeepSeek look.
  bool _novel(String text) {
    final weekAgo = DateTime.now().subtract(const Duration(days: 7));
    final times = [
      for (final e in store.events)
        if (e.kind == EventKind.sight &&
            e.text == text &&
            e.time.isAfter(weekAgo))
          e,
    ];
    return times.length <= 1; // Just the event noted a moment ago.
  }

  /// An immediate reaction without thinking: the face at once, and a
  /// motion when allowed (at most every 15 s).
  void _reflex({String? face, String? motion}) {
    if (face != null) brain.onFace?.call(face);
    if (motion == null || !gestureMotions || !ble.connected) return;
    final now = DateTime.now();
    final last = _lastMotionAt;
    if (motion != 'stop' &&
        last != null &&
        now.difference(last) < const Duration(seconds: 15)) {
      return;
    }
    _lastMotionAt = now;
    ble.control(command: motion).catchError((_) {});
  }

  // --- DeepSeek look -------------------------------------------------------

  /// Asks DeepSeek what is in the current photo; the answer, in the
  /// robot's words, becomes an event (and so a thought). [automatic] looks
  /// respect the DeepSeek budget and happen at most every 30 minutes.
  /// Returns the answer, or null when it could not look.
  Future<String?> look({bool automatic = false, String? reason}) async {
    final jpeg = frame;
    if (looking || jpeg == null) return null;
    if (!await DeepSeekBudget.shared.isEnabled()) return null;
    final apiKey = await DeepSeekKeyStore().read();
    if (apiKey == null) return null;
    final budget = DeepSeekBudget.shared;
    final trigger = automatic ? '自动：${reason ?? '看到新东西'}' : '主人让我看看';
    final now = DateTime.now();
    if (automatic) {
      final last = _lastAutoLookAt;
      if (last != null && now.difference(last) < const Duration(minutes: 30)) {
        return null;
      }
      final blocked = await budget.blockReason();
      if (blocked != null) {
        await budget.record(
          kind: 'deep_vision',
          status: 'blocked',
          trigger: trigger,
          result: blocked,
        );
        return null;
      }
      _lastAutoLookAt = now;
    }
    looking = true;
    notifyListeners();
    final clock = Stopwatch()..start();
    try {
      final reply = await DeepSeekService().describeImage(
        apiKey: apiKey,
        jpeg: jpeg,
        system:
            '$robotPersona\n这是你用头上的摄像头刚拍到的画面。用第一人称、像这台聪明的机器人那样，'
            '说说你看到了什么、注意到的细节，以及你的判断或打算。两三句话，不超过 80 字，不要编造看不清的东西。',
        question: [
          '本地识别的结果：${tracker.describe(now)}',
          if (reason != null) '触发：$reason',
          '你看到了什么？',
        ].join('\n'),
      );
      final text = reply.content.trim();
      lastLook = text;
      lastLookAt = DateTime.now();
      brain.note(
        EventKind.sight,
        '我仔细看了看：$text',
        curiosity: -0.1,
        valence: 0.05,
      );
      await budget.record(
        kind: 'deep_vision',
        status: 'ok',
        trigger: trigger,
        result: text,
        promptTokens: reply.promptTokens,
        completionTokens: reply.completionTokens,
        durationMs: clock.elapsedMilliseconds,
      );
      return text;
    } catch (e) {
      await budget.record(
        kind: 'deep_vision',
        status: 'failed',
        trigger: trigger,
        result: DeepSeekService.describeError(e),
        durationMs: clock.elapsedMilliseconds,
      );
      rethrow;
    } finally {
      looking = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ble.removeListener(_update);
    brain.removeListener(_update);
    enabled = false;
    _channel.invokeMethod<void>('close').catchError((_) {});
    super.dispose();
  }
}
