import 'dart:async';
import 'dart:io';

import 'package:bonsoir/bonsoir.dart';
import 'package:flutter/foundation.dart';

import '../brain/shallow_brain.dart';
import '../data/app_database.dart';
import '../notice/wechat_notice.dart';
import 'desk_pet_protocol.dart';

/// Mirrors the shallow brain onto the macOS desktop pet over the local
/// network: finds the pet with Bonjour, connects with a WebSocket and sends
/// the brain's phase, mood and each new thought, and WeChat messages when
/// [syncNotices] is on (`docs/desk-pet-protocol.md`).
class DeskPetLink extends ChangeNotifier {
  DeskPetLink({required this.brain});

  final ShallowBrain brain;
  final _db = AppDatabase.shared;

  bool enabled = true;

  /// Also forward WeChat messages (Android).
  bool syncNotices = true;

  /// Bonjour name of the connected Mac, or null.
  String? connectedTo;

  bool get connected => _socket != null;

  BonsoirDiscovery? _discovery;
  StreamSubscription<BonsoirDiscoveryEvent>? _events;
  BonsoirService? _candidate;
  Timer? _retry;
  WebSocket? _socket;
  bool _connecting = false;
  bool _disposed = false;
  String? _sentBrain;
  int _sentSerial = 0;

  Future<void> init() async {
    enabled = await _db.setting('desk_pet_enabled') != '0';
    syncNotices = await _db.setting('desk_pet_notices') != '0';
    _sentSerial = brain.bubbleSerial;
    brain.addListener(_onBrain);
    _update();
    notifyListeners();
  }

  Future<void> setEnabled(bool value) async {
    enabled = value;
    await _db.setSetting('desk_pet_enabled', value ? '1' : '0');
    _update();
    notifyListeners();
  }

  Future<void> setSyncNotices(bool value) async {
    syncNotices = value;
    await _db.setSetting('desk_pet_notices', value ? '1' : '0');
    notifyListeners();
  }

  /// Whether a WeChat message would reach the pet now.
  bool get canSendNotice => enabled && syncNotices && connected;

  /// Shows a WeChat message on the pet, waving when [command] is given
  /// (the pet only knows the wave).
  Future<void> sendNotice(WechatNotice notice, {String? command}) async {
    final sent = _send(
      DeskPetProtocol.notice(
        title: notice.title,
        text: notice.text,
        bitmap: notice.bitmap,
        wave: command != null,
      ),
    );
    if (!sent) throw StateError('desk pet not connected');
  }

  void _update() {
    if (_disposed) return;
    if (!enabled) {
      _candidate = null;
      _retry?.cancel();
      _retry = null;
      unawaited(_stopDiscovery());
      _socket?.close();
      _onClosed(_socket);
    } else if (_socket == null) {
      unawaited(_startDiscovery());
      _retry ??= Timer.periodic(const Duration(seconds: 3), (_) {
        if (_candidate case final service?) unawaited(_connect(service));
      });
    }
  }

  Future<void> _startDiscovery() async {
    if (_discovery != null) return;
    final discovery = _discovery = BonsoirDiscovery(
      type: DeskPetProtocol.serviceType,
    );
    try {
      await discovery.initialize();
      _events = discovery.eventStream?.listen(
        (event) => _onDiscovery(discovery, event),
      );
      await discovery.start();
    } catch (e) {
      debugPrint('Desk pet discovery failed: $e');
      if (_discovery == discovery) {
        _discovery = null;
        await _events?.cancel();
        _events = null;
      }
    }
  }

  Future<void> _stopDiscovery() async {
    final discovery = _discovery;
    _discovery = null;
    await _events?.cancel();
    _events = null;
    try {
      await discovery?.stop();
    } catch (_) {}
  }

  void _onDiscovery(BonsoirDiscovery discovery, BonsoirDiscoveryEvent event) {
    switch (event) {
      case BonsoirDiscoveryServiceFoundEvent(:final service):
        unawaited(service.resolve(discovery.serviceResolver));
      case BonsoirDiscoveryServiceResolvedEvent(:final service) ||
          BonsoirDiscoveryServiceUpdatedEvent(:final service):
        if (service.hostAddresses.isEmpty) return;
        _candidate = service;
        unawaited(_connect(service));
      case BonsoirDiscoveryServiceLostEvent(:final service):
        if (_candidate?.name == service.name) _candidate = null;
      default:
        break;
    }
  }

  /// Prefers IPv4: link-local IPv6 needs a zone the URI cannot carry.
  static String? _address(BonsoirService service) {
    final addresses = service.hostAddresses;
    for (final address in addresses) {
      if (InternetAddress.tryParse(address)?.type == InternetAddressType.IPv4) {
        return address;
      }
    }
    return addresses.firstOrNull;
  }

  Future<void> _connect(BonsoirService service) async {
    if (_socket != null || _connecting || !enabled || _disposed) return;
    final address = _address(service);
    if (address == null) return;
    _connecting = true;
    try {
      final socket = await WebSocket.connect(
        Uri(
          scheme: 'ws',
          host: address,
          port: service.port,
          path: '/',
        ).toString(),
        customClient: HttpClient()
          ..connectionTimeout = const Duration(seconds: 5),
      );
      if (!enabled || _disposed) {
        await socket.close();
        return;
      }
      socket.pingInterval = const Duration(seconds: 5);
      _socket = socket;
      connectedTo = service.name;
      _retry?.cancel();
      _retry = null;
      socket.listen(
        (_) {},
        onDone: () => _onClosed(socket),
        onError: (_) => _onClosed(socket),
        cancelOnError: true,
      );
      _sentBrain = null;
      _send(DeskPetProtocol.hello());
      _sendBrain();
      unawaited(_stopDiscovery());
    } catch (e) {
      debugPrint('Desk pet connect failed: $e');
    } finally {
      _connecting = false;
      if (!_disposed) notifyListeners();
    }
  }

  void _onClosed(WebSocket? socket) {
    if (socket == null || _socket != socket) return;
    _socket = null;
    connectedTo = null;
    if (_disposed) return;
    _update();
    notifyListeners();
  }

  void _onBrain() {
    if (brain.bubbleSerial != _sentSerial) {
      _sentSerial = brain.bubbleSerial;
      if (brain.latest case final thought?) {
        _send(DeskPetProtocol.thought(thought.text, thought.mood));
      }
    }
    _sendBrain();
  }

  /// Sent on every change of phase or mood; the brain notifies far more
  /// often (urge), so repeats are dropped.
  void _sendBrain() {
    final message = DeskPetProtocol.brain(brain.phase.name, brain.state.mood);
    if (message != _sentBrain && _send(message)) _sentBrain = message;
  }

  bool _send(String message) {
    final socket = _socket;
    if (socket == null) return false;
    try {
      socket.add(message);
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    brain.removeListener(_onBrain);
    _retry?.cancel();
    unawaited(_stopDiscovery());
    _socket?.close();
    super.dispose();
  }
}
