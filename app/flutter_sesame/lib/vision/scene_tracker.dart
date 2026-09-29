import 'object_labels.dart';

/// One analysed camera frame.
class EyeObservation {
  const EyeObservation({
    required this.time,
    required this.labels,
    this.gesture,
    this.gestureScore = 0,
    this.brightness = 0.5,
    this.motion = 0,
  });

  factory EyeObservation.fromMap(DateTime time, Map<Object?, Object?> map) {
    final labels = <String, double>{};
    for (final raw in map['objects'] as List? ?? const []) {
      if (raw is! Map) continue;
      final label = raw['label'] as String?;
      final score = (raw['score'] as num?)?.toDouble() ?? 0;
      if (label == null) continue;
      if (score > (labels[label] ?? 0)) labels[label] = score;
    }
    final gesture = map['gesture'];
    return EyeObservation(
      time: time,
      labels: labels,
      gesture: gesture is Map ? gesture['category'] as String? : null,
      gestureScore: gesture is Map
          ? (gesture['score'] as num?)?.toDouble() ?? 0
          : 0,
      brightness: (map['brightness'] as num?)?.toDouble() ?? 0.5,
      motion: (map['motion'] as num?)?.toDouble() ?? 0,
    );
  }

  final DateTime time;

  /// COCO label → best score in the frame.
  final Map<String, double> labels;

  /// MediaPipe gesture category (`Thumb_Up`, `Victory`, …), if a hand shows.
  final String? gesture;
  final double gestureScore;
  final double brightness;
  final double motion;
}

enum SightKind {
  personArrived,
  personLeft,
  longPresence,
  object,
  objectGone,
  gesture,
  lightsOff,
  lightsOn,
  movement,
}

/// Something worth telling the brain.
class SightEvent {
  const SightEvent(
    this.kind,
    this.text, {
    this.label,
    this.gesture,
    this.minutes,
  });

  final SightKind kind;
  final String text;
  final String? label;
  final String? gesture;
  final int? minutes;
}

const gestureNames = <String, String>{
  'Thumb_Up': '竖大拇指',
  'Thumb_Down': '大拇指朝下',
  'Victory': '比耶（✌️）',
  'Open_Palm': '张开手掌',
  'Closed_Fist': '握拳',
  'Pointing_Up': '食指朝上',
  'ILoveYou': '“我爱你”手势',
};

/// Turns a stream of noisy frame analyses into events: something must be
/// seen in two frames in a row to count, and gone for a while before it is
/// "gone", so one false detection never becomes a story.
class SceneTracker {
  /// Someone counts as present after two frames, gone after this.
  static const personGrace = Duration(seconds: 15);

  /// An object is forgotten after this long unseen; seen again later it is
  /// "new" again.
  static const objectGrace = Duration(seconds: 60);

  /// A continuous presence reminder every so often (sitting too long).
  static const presenceReminder = Duration(minutes: 45);

  static const _gestureCooldown = Duration(seconds: 8);
  static const _movementCooldown = Duration(seconds: 60);

  DateTime? personSince;
  DateTime? _personLastSeen;
  bool _personCandidate = false;
  DateTime? _presenceNoted;

  /// Visible objects (not people): label → first and last seen.
  final objects = <String, ({DateTime since, DateTime last})>{};
  final _objectCandidates = <String>{};

  String? _gestureCandidate;
  final _gestureAt = <String, DateTime>{};
  DateTime? _movementAt;
  double? brightness;
  bool? _lit;
  EyeObservation? last;

  bool get personPresent => personSince != null;

  List<SightEvent> add(EyeObservation o) {
    final events = <SightEvent>[];
    final now = o.time;
    last = o;

    // People.
    final person = (o.labels['person'] ?? 0) >= 0.5;
    if (person) {
      _personLastSeen = now;
      if (personSince == null) {
        if (_personCandidate) {
          personSince = now;
          _presenceNoted = now;
          events.add(const SightEvent(SightKind.personArrived, '看到有人来到我面前'));
        }
        _personCandidate = true;
      }
    } else {
      _personCandidate = false;
      final since = personSince;
      final lastSeen = _personLastSeen;
      if (since != null &&
          lastSeen != null &&
          now.difference(lastSeen) > personGrace) {
        final minutes = lastSeen.difference(since).inMinutes;
        personSince = null;
        events.add(
          SightEvent(
            SightKind.personLeft,
            minutes >= 1 ? '面前的人离开了（待了 $minutes 分钟）' : '面前的人离开了',
            minutes: minutes,
          ),
        );
      }
    }
    final noted = _presenceNoted;
    if (personSince != null &&
        noted != null &&
        now.difference(noted) >= presenceReminder) {
      _presenceNoted = now;
      final minutes = now.difference(personSince!).inMinutes;
      events.add(
        SightEvent(
          SightKind.longPresence,
          '主人已经在我面前待了 $minutes 分钟没离开',
          minutes: minutes,
        ),
      );
    }

    // Objects.
    final seen = {
      for (final MapEntry(:key, :value) in o.labels.entries)
        if (key != 'person' && value >= 0.5) key,
    };
    for (final label in seen) {
      final known = objects[label];
      if (known != null) {
        objects[label] = (since: known.since, last: now);
      } else if (_objectCandidates.contains(label)) {
        objects[label] = (since: now, last: now);
        events.add(
          SightEvent(
            SightKind.object,
            '看到了${objectLabelZh(label)}',
            label: label,
          ),
        );
      }
    }
    _objectCandidates
      ..clear()
      ..addAll(seen.where((l) => !objects.containsKey(l)));
    final gone = [
      for (final MapEntry(:key, :value) in objects.entries)
        if (now.difference(value.last) > objectGrace) key,
    ];
    for (final label in gone) {
      final entry = objects.remove(label)!;
      if (entry.last.difference(entry.since) >= const Duration(minutes: 2)) {
        events.add(
          SightEvent(
            SightKind.objectGone,
            '${objectLabelZh(label)}不见了',
            label: label,
          ),
        );
      }
    }

    // Gestures: the same one in two frames, then a cooldown.
    final gesture =
        o.gesture != null && o.gesture != 'None' && o.gestureScore >= 0.6
        ? o.gesture
        : null;
    if (gesture != null && gesture == _gestureCandidate) {
      final lastAt = _gestureAt[gesture];
      if (lastAt == null || now.difference(lastAt) > _gestureCooldown) {
        _gestureAt[gesture] = now;
        events.add(
          SightEvent(
            SightKind.gesture,
            '有人对我${gestureNames[gesture] ?? gesture}',
            gesture: gesture,
          ),
        );
      }
    }
    _gestureCandidate = gesture;

    // Light: the smoothed brightness crossing into dark or back into
    // light (with a gap between the two, so it does not flicker).
    final previous = brightness;
    final smooth = brightness = previous == null
        ? o.brightness
        : previous * 0.6 + o.brightness * 0.4;
    final lit = _lit;
    if (smooth > 0.3) {
      _lit = true;
      if (lit == false) {
        events.add(const SightEvent(SightKind.lightsOn, '灯亮了，又能看清了'));
      }
    } else if (smooth < 0.12) {
      _lit = false;
      if (lit == true) {
        events.add(const SightEvent(SightKind.lightsOff, '灯暗下来了，眼前一片黑'));
      }
    }

    // Something moving with nobody there.
    final movedAt = _movementAt;
    if (!person &&
        o.motion > 0.18 &&
        (movedAt == null || now.difference(movedAt) > _movementCooldown)) {
      _movementAt = now;
      events.add(const SightEvent(SightKind.movement, '画面里有东西在动，但没看到人'));
    }
    return events;
  }

  /// What the eyes see right now, for the brain's prompt.
  String describe(DateTime now) {
    final parts = <String>[
      if (personSince case final since?)
        '面前有人（${now.difference(since).inMinutes < 1 ? '刚来' : '已 ${now.difference(since).inMinutes} 分钟'}）'
      else
        '面前没有人',
      if (objects.isNotEmpty) '看到：${objects.keys.map(objectLabelZh).join('、')}',
      switch (brightness) {
        null => '',
        < 0.12 => '光线很暗',
        < 0.3 => '光线偏暗',
        _ => '光线正常',
      },
    ]..removeWhere((p) => p.isEmpty);
    return parts.join('；');
  }
}
