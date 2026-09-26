import 'dart:math';

/// One rock-paper-scissors hand.
enum RpsHand {
  rock('石头', '✊'),
  scissors('剪刀', '✌️'),
  paper('布', '✋');

  const RpsHand(this.label, this.emoji);

  final String label;
  final String emoji;

  /// Firmware OLED face showing this hand (`firmware/face-bitmaps.h`).
  String get face => 'rps_$name';

  bool beats(RpsHand other) => switch (this) {
    rock => other == scissors,
    scissors => other == paper,
    paper => other == rock,
  };

  /// Maps a MediaPipe gesture recognizer category to a hand; other gestures
  /// (thumbs up, pointing, ...) and `None` are not a hand.
  static RpsHand? fromGesture(String category) => switch (category) {
    'Closed_Fist' => rock,
    'Victory' => scissors,
    'Open_Palm' => paper,
    _ => null,
  };

  static RpsHand random([Random? random]) =>
      values[(random ?? Random()).nextInt(values.length)];
}

enum RpsOutcome {
  playerWins('你赢了！'),
  robotWins('机器人赢了！'),
  draw('平局');

  const RpsOutcome(this.label);

  final String label;

  static RpsOutcome judge(RpsHand player, RpsHand robot) {
    if (player == robot) return draw;
    return player.beats(robot) ? playerWins : robotWins;
  }
}

/// What the robot does after a round: an optional firmware motion and the
/// face shown during it.
typedef RobotReaction = ({String? command, String face});

RobotReaction robotReaction(RpsOutcome outcome) => switch (outcome) {
  RpsOutcome.robotWins => (command: 'dance', face: 'happy'),
  RpsOutcome.playerWins => (command: 'shrug', face: 'sad'),
  RpsOutcome.draw => (command: null, face: 'surprised'),
};

/// Reports a hand only once it has been recognized in [frames] consecutive
/// frames, so a hand passing through another shape mid-throw is ignored.
class HandStabilizer {
  HandStabilizer({this.frames = 3});

  final int frames;
  RpsHand? _last;
  int _count = 0;

  /// Adds one frame's hand (`null` when none) and returns the stable hand.
  RpsHand? add(RpsHand? hand) {
    if (hand != null && hand == _last) {
      _count++;
    } else {
      _last = hand;
      _count = hand == null ? 0 : 1;
    }
    return _count >= frames ? _last : null;
  }

  void reset() {
    _last = null;
    _count = 0;
  }
}
