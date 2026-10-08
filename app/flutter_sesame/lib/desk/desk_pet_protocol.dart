import 'dart:convert';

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

  static String _encode(String type, Map<String, Object> fields) =>
      jsonEncode({'v': version, 'type': type, ...fields});
}
