import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ble/ble_robot_controller.dart';
import '../ui/ui.dart';
import 'program_runner.dart';

/// One block of the program: a firmware motion.
typedef ProgramBlock = ({String command, String label, IconData icon});

const programBlocks = <ProgramBlock>[
  (command: 'forward', label: '前进', icon: Icons.arrow_upward),
  (command: 'left', label: '转弯', icon: Icons.turn_left),
  (command: 'wave', label: '挥手', icon: Icons.waving_hand),
];

/// Block programming for children: long-press a block and drag it to change
/// the order, then run the whole sequence on the robot.
class ProgramPage extends StatefulWidget {
  const ProgramPage({super.key, required this.ble, this.poll});

  final BleRobotController ble;

  /// Overrides how often a running block checks the robot, for tests.
  final Duration? poll;

  @override
  State<ProgramPage> createState() => _ProgramPageState();
}

class _ProgramPageState extends State<ProgramPage> {
  static const _blockHeight = 148.0;
  static const _arrowSize = 20.0;
  static const _blockGap = _arrowSize + Spacing.sm;

  late final ProgramRunner _runner = widget.poll == null
      ? ProgramRunner(widget.ble)
      : ProgramRunner(widget.ble, poll: widget.poll!);
  final _order = List.of(programBlocks);

  @override
  void dispose() {
    // The robot must not keep walking with nobody watching the stop button.
    if (_runner.running) _runner.stop().catchError((_) {});
    _runner.dispose();
    super.dispose();
  }

  static String _describe(Object error) =>
      error is StateError ? error.message : '$error';

  Future<void> _run() async {
    if (!widget.ble.connected) {
      showToast(context, connectFirst);
      return;
    }
    try {
      await _runner.run([for (final block in _order) block.command]);
    } catch (error) {
      if (mounted) showToast(context, '运行失败：${_describe(error)}');
    }
  }

  Future<void> _stop() async {
    try {
      await _runner.stop();
    } catch (error) {
      if (mounted) showToast(context, '停止失败：${_describe(error)}');
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('积木编程')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: _runner,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.all(Spacing.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: Center(child: _blocks())),
              _runner.running
                  ? FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(64),
                        backgroundColor: Theme.of(context).colorScheme.error,
                        foregroundColor: Theme.of(context).colorScheme.onError,
                      ),
                      onPressed: _stop,
                      icon: const Icon(Icons.stop_circle_outlined),
                      label: const Text('停止'),
                    )
                  : FilledButton.icon(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size.fromHeight(64),
                      ),
                      onPressed: _run,
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('运行'),
                    ),
            ],
          ),
        ),
      ),
    ),
  );

  /// The blocks in equal slots, with fixed arrows between the slots so they
  /// keep showing the direction while a block is dragged over them.
  Widget _blocks() => LayoutBuilder(
    builder: (context, constraints) {
      final slot = constraints.maxWidth / _order.length;
      return SizedBox(
        height: _blockHeight,
        child: Stack(
          children: [
            for (var i = 1; i < _order.length; i++)
              Positioned(
                left: slot * i - _arrowSize / 2,
                top: 0,
                bottom: 0,
                child: Icon(
                  Icons.arrow_forward,
                  size: _arrowSize,
                  color: Theme.of(context).colorScheme.outline,
                ),
              ),
            ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              itemExtent: slot,
              itemCount: _order.length,
              onReorderStart: (_) => HapticFeedback.mediumImpact(),
              onReorderItem: (from, to) =>
                  setState(() => _order.insert(to, _order.removeAt(from))),
              proxyDecorator: (child, _, animation) => ScaleTransition(
                scale: Tween(begin: 1.0, end: 1.1).animate(animation),
                child: Material(type: MaterialType.transparency, child: child),
              ),
              itemBuilder: (context, index) {
                final block = _order[index];
                return ReorderableDelayedDragStartListener(
                  key: ValueKey(block.command),
                  index: index,
                  enabled: !_runner.running,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: _blockGap / 2,
                    ),
                    child: _ProgramBlockView(
                      block: block,
                      active: _runner.current == block.command,
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      );
    },
  );
}

class _ProgramBlockView extends StatelessWidget {
  const _ProgramBlockView({required this.block, required this.active});

  final ProgramBlock block;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (background, foreground) = active
        ? (scheme.primary, scheme.onPrimary)
        : switch (block.command) {
            'forward' => (scheme.primaryContainer, scheme.onPrimaryContainer),
            'left' => (scheme.secondaryContainer, scheme.onSecondaryContainer),
            _ => (scheme.tertiaryContainer, scheme.onTertiaryContainer),
          };
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(Radii.lg),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(block.icon, size: 44, color: foreground),
          const SizedBox(height: Spacing.sm),
          Text(
            block.label,
            style: theme.textTheme.titleMedium?.copyWith(color: foreground),
          ),
        ],
      ),
    );
  }
}
