import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../ble/ble_robot_controller.dart';
import '../ui/ui.dart';
import 'camera_ota.dart';

/// Updates the ESP32-CAM module's firmware over Wi-Fi: pick a `.bin`, then
/// the robot authorizes the upload and the module restarts into it.
class CameraOtaPage extends StatefulWidget {
  const CameraOtaPage({
    super.key,
    required this.ble,
    required this.host,
    this.currentVersion,
  });

  final BleRobotController ble;

  /// The module's address on the LAN.
  final String host;
  final String? currentVersion;

  @override
  State<CameraOtaPage> createState() => _CameraOtaPageState();
}

class _CameraOtaPageState extends State<CameraOtaPage> {
  final _updater = CameraOtaUpdater();
  late String? _current = widget.currentVersion;
  CameraFirmware? _firmware;
  String? _fileName;
  CameraOtaPhase? _phase;
  double? _fraction;
  String? _error;

  bool get _busy =>
      _phase != null && _phase != CameraOtaPhase.done && _error == null;

  @override
  void initState() {
    super.initState();
    if (_current == null) _refreshVersion();
  }

  Future<void> _refreshVersion() async {
    final status = await fetchCameraModuleStatus(widget.host);
    if (mounted && status != null) setState(() => _current = status.version);
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(dialogTitle: '选择摄像头固件');
    if (files.isEmpty || !mounted) return;
    final file = files.first;
    try {
      final firmware = CameraFirmware.parse(await file.readAsBytes());
      setState(() {
        _firmware = firmware;
        _fileName = file.name;
        _phase = null;
        _error = null;
      });
    } on FormatException catch (e) {
      if (mounted) showToast(context, e.message);
    }
  }

  Future<void> _start() async {
    final firmware = _firmware;
    if (firmware == null) return;
    final ok = await confirmAction(
      context,
      title: '升级到 ${firmware.version}',
      message: '升级约需 1 分钟，期间画面中断，不要断电',
      confirm: '升级',
    );
    if (!ok || !mounted) return;
    setState(() {
      _error = null;
      _phase = CameraOtaPhase.authorizing;
      _fraction = null;
    });
    try {
      await _updater.run(
        host: widget.host,
        firmware: firmware,
        grant: widget.ble.cameraOtaToken,
        onProgress: (phase, fraction) {
          if (mounted) {
            setState(() {
              _phase = phase;
              _fraction = fraction;
            });
          }
        },
      );
      if (mounted) setState(() => _current = firmware.version);
    } catch (e) {
      if (mounted) setState(() => _error = e is StateError ? e.message : '$e');
    }
  }

  String get _phaseText => switch (_phase) {
    CameraOtaPhase.authorizing => '授权中…',
    CameraOtaPhase.uploading => '上传中… ${((_fraction ?? 0) * 100).round()}%',
    CameraOtaPhase.restarting => '重启中…',
    CameraOtaPhase.done => '升级完成',
    null => '',
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final firmware = _firmware;
    final phase = _phase;
    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(title: const Text('摄像头固件')),
        body: ListView(
          children: [
            ListTile(
              leading: const Icon(Icons.memory),
              title: const Text('当前版本'),
              trailing: Text(_current ?? '—'),
            ),
            ListTile(
              leading: const Icon(Icons.file_open_outlined),
              title: const Text('升级文件'),
              subtitle: _fileName == null ? null : Text(_fileName!),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [Text(firmware?.version ?? '选择'), chevron],
              ),
              onTap: _busy ? null : _pick,
            ),
            if (phase != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Spacing.lg,
                  Spacing.lg,
                  Spacing.lg,
                  Spacing.sm,
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(Radii.sm),
                  child: LinearProgressIndicator(
                    minHeight: 8,
                    // Indeterminate while authorizing and restarting.
                    value: switch (phase) {
                      CameraOtaPhase.uploading => _fraction,
                      CameraOtaPhase.done => 1,
                      _ when _error != null => 0,
                      _ => null,
                    },
                    color: phase == CameraOtaPhase.done ? colors.success : null,
                  ),
                ),
              ),
              if (_error == null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.lg),
                  child: Row(
                    children: [
                      if (phase == CameraOtaPhase.done)
                        Icon(Icons.check_circle, color: colors.success)
                      else
                        const SizedBox.shrink(),
                      if (phase == CameraOtaPhase.done)
                        const SizedBox(width: Spacing.sm),
                      Text(_phaseText),
                    ],
                  ),
                ),
            ],
            if (_error case final error?)
              ErrorBanner('升级失败：$error', actionLabel: '重试', onAction: _start),
            Padding(
              padding: const EdgeInsets.all(Spacing.lg),
              child: FilledButton(
                onPressed: firmware == null || _busy ? null : _start,
                child: const Text('开始升级'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
