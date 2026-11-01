import 'package:flutter_sesame/ble/ble_robot_controller.dart';
import 'package:flutter_sesame/brain/doodle.dart';
import 'package:flutter_sesame/brain/doodle_artist.dart';
import 'package:flutter_sesame/brain/doodle_mirror.dart';
import 'package:flutter_sesame/memory/mind_store.dart';
import 'package:flutter_sesame/sketch/pixel_sketch.dart';
import 'package:flutter_test/flutter_test.dart';

/// A connected robot that records the canvas requests.
class _FakeRobot extends BleRobotController {
  _FakeRobot({this.canvas = true});

  final bool canvas;
  final sent = <String>[];

  @override
  bool get connected => true;

  @override
  bool get supportsCanvas => canvas;

  @override
  Future<void> canvasClear(int background) async =>
      sent.add('clear ${background.toRadixString(16)}');

  @override
  Future<void> canvasPaint(int rgb, List<int> cells) async =>
      sent.add('paint ${rgb.toRadixString(16)} $cells');

  @override
  Future<void> canvasClose() async => sent.add('close');
}

/// An artist the test draws with by hand.
class _FakeArtist extends DoodleArtist {
  _FakeArtist() : super(pace: 0);

  void set(DoodlePhase value, [Map<int, String> pixels = const {}]) {
    phase = value;
    pixels.forEach((cell, symbol) => cells[cell] = symbol);
    notifyListeners();
  }
}

void main() {
  late _FakeArtist artist;
  final store = MindStore.shared;

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 30));

  setUp(() {
    artist = _FakeArtist();
    store.doodle = null;
    store.doodleHidden = false;
  });
  tearDown(() => artist.dispose());

  DoodleMirror mirror(_FakeRobot robot) => DoodleMirror(
    ble: robot,
    artist: artist,
    store: store,
    interval: const Duration(milliseconds: 5),
  )..init();

  final red = pixelPalette.firstWhere((c) => c.symbol == 'R');
  final redRgb = (red.color.toARGB32() & 0xffffff).toRadixString(16);

  Doodle picture(List<int> cells) => Doodle(
    time: DateTime(2026, 11, 1),
    title: '',
    intent: '',
    caption: '',
    strokes: [DoodleStroke(say: '', symbol: 'R', cells: cells)],
  );

  test(
    'mirrors strokes and keeps the picture until the bubble closes',
    () async {
      final robot = _FakeRobot();
      final m = mirror(robot);
      artist.set(DoodlePhase.planning);
      await settle();
      expect(robot.sent, isEmpty, reason: 'nothing to show while planning');

      artist.set(DoodlePhase.drawing, {0: 'R'});
      artist.set(DoodlePhase.drawing, {1: 'R'});
      await settle();
      expect(robot.sent, ['clear 2a2a2a', 'paint $redRgb [0, 1]']);

      artist.set(DoodlePhase.drawing, {1: emptySymbol});
      await settle();
      artist.set(DoodlePhase.idle);
      store.setDoodle(picture([0]));
      await settle();
      expect(robot.sent.skip(2), [
        'paint 2a2a2a [1]',
      ], reason: 'the finished picture stays up');

      store.hideDoodle();
      await settle();
      expect(robot.sent.last, 'close');
      m.dispose();
    },
  );

  test('planning the next picture keeps the last one up', () async {
    store.setDoodle(picture([3]));
    final robot = _FakeRobot();
    final m = mirror(robot);
    await settle();
    expect(robot.sent, ['clear 2a2a2a', 'paint $redRgb [3]']);

    artist.set(DoodlePhase.planning);
    await settle();
    expect(robot.sent, hasLength(2));

    artist.set(DoodlePhase.drawing, {4: 'R'});
    await settle();
    expect(robot.sent.skip(2), ['paint 2a2a2a [3]', 'paint $redRgb [4]']);
    m.dispose();
  });

  test('a robot without a canvas gets nothing', () async {
    final robot = _FakeRobot(canvas: false);
    final m = mirror(robot);
    artist.set(DoodlePhase.drawing, {5: 'R'});
    artist.set(DoodlePhase.idle);
    await settle();
    expect(robot.sent, isEmpty);
    m.dispose();
  });
}
