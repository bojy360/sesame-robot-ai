import 'dart:convert';
import 'dart:typed_data';

/// Messages to the macOS desktop pet; see `docs/desk-pet-protocol.md`.
abstract final class DeskPetProtocol {
  static const version = 1;

  /// Bonjour service type the desktop pet advertises.
  static const serviceType = '_sesame-pet._tcp';

  static String hello() => _encode('hello', const {});

  /// The shallow brain's phase (`BrainPhase.name`) and current mood.
  static String brain(String phase, String mood) =>
      _encode('brain', {'phase': phase, 'mood': mood});

  /// A thought that just landed.
  static String thought(String text, String mood) =>
      _encode('thought', {'text': text, 'mood': mood});

  /// A WeChat message: sender and text for the bubble, the robot's 128×64
  /// OLED bitmap (image2cpp layout), and whether to wave.
  static String notice({
    required String title,
    required String text,
    required Uint8List bitmap,
    required bool wave,
  }) => _encode('notice', {
    'title': title,
    'text': text,
    'bitmap': base64Encode(bitmap),
    'wave': wave,
  });

  static String _encode(String type, Map<String, Object> fields) =>
      jsonEncode({'v': version, 'type': type, ...fields});
}
