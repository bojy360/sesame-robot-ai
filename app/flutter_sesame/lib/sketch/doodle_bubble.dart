import 'package:flutter/material.dart';

import '../brain/doodle.dart';
import '../brain/doodle_artist.dart';
import '../brain/mind_state.dart' show ago;
import '../ui/ui.dart';
import 'pixel_preview.dart';

/// The robot's picture for the owner, pinned on the home page next to the
/// model. While [artist] is drawing it shows the canvas filling in pixel
/// by pixel with what the robot is drawing; afterwards the latest picture
/// stays until the next one or until closed with the X. Tapping a finished
/// picture opens it in 画板.
class DoodleBubble extends StatelessWidget {
  const DoodleBubble({
    super.key,
    required this.doodle,
    required this.artist,
    required this.onTap,
    required this.onClose,
  });

  final Doodle? doodle;
  final DoodleArtist artist;
  final VoidCallback onTap;
  final VoidCallback onClose;

  static const _picture = 128.0;

  /// How far the close button sticks out of the bubble's corner.
  static const _closeInset = 10.0;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: artist,
    builder: (context, _) {
      final theme = Theme.of(context);
      final colors = theme.colorScheme;
      final doodle = this.doodle;
      final drawing = artist.busy;
      if (doodle == null && !drawing) return const SizedBox.shrink();
      final background = colors.surfaceContainerHighest;
      final caption = theme.textTheme.bodySmall?.copyWith(
        color: colors.onSurface,
      );
      final meta = theme.textTheme.labelSmall?.copyWith(
        color: colors.onSurfaceVariant,
      );
      final bubble = Semantics(
        button: !drawing,
        label: '小蛛的画',
        child: Material(
          color: colors.surfaceContainerHigh,
          elevation: 2,
          borderRadius: BorderRadius.circular(Radii.md),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: drawing ? null : onTap,
            child: Padding(
              padding: const EdgeInsets.all(Spacing.sm),
              // Fixed width: the text wraps under the picture, so the
              // bubble keeps its size while drawing, when done and when the
              // close button shows.
              child: SizedBox(
                width: _picture,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(Radii.sm),
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          PixelPreview(
                            rows: drawing ? artist.rows : doodle!.rows,
                            size: _picture,
                            background: background,
                          ),
                          if (artist.phase == DoodlePhase.planning)
                            Icon(Icons.brush_rounded, color: colors.primary),
                        ],
                      ),
                    ),
                    const SizedBox(height: Spacing.xs),
                    if (drawing) ...[
                      Text(
                        artist.say,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: caption,
                      ),
                      if (artist.title.isNotEmpty)
                        Text('在画${artist.title}', style: meta),
                    ] else ...[
                      if (doodle!.caption.isNotEmpty)
                        Text(
                          doodle.caption,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: caption,
                        ),
                      Text(
                        [
                          if (doodle.intent.isNotEmpty) doodle.intent,
                          ago(doodle.time, DateTime.now()),
                        ].join(' · '),
                        style: meta,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      // Room above and left of the bubble for the close button, which
      // sits on its top-left corner (the bubble hugs the right edge). Kept
      // while drawing too, so the bubble does not jump when it finishes.
      return Stack(
        children: [
          Padding(
            padding: const EdgeInsets.only(top: _closeInset, left: _closeInset),
            child: bubble,
          ),
          if (!drawing)
            Positioned(
              top: 0,
              left: 0,
              child: IconButton.filledTonal(
                tooltip: '关闭',
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                iconSize: 18,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 28,
                  height: 28,
                ),
                icon: const Icon(Icons.close),
                onPressed: onClose,
              ),
            ),
        ],
      );
    },
  );
}
