/// The one-row action strip under a collection header (album, playlist, Liked, a
/// collection): Play and Shuffle pills, then round icon buttons (heart / plus, share,
/// download). It is a Row, never a Wrap: the pills share what is left and their labels
/// shrink to fit, so the buttons stay on one line at 360 dp and with big text.
library;

import 'package:flutter/material.dart';

import '../../../design/design.dart';

/// One round icon button in the strip.
class CollectionRound {
  const CollectionRound({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.amber = false,
    this.key,
    this.semanticLabel,
  });
  final SereneIconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool amber;
  final Key? key;
  final String? semanticLabel;
}

class CollectionActionRow extends StatelessWidget {
  const CollectionActionRow({
    super.key,
    required this.onPlay,
    required this.onShuffle,
    this.rounds = const [],
    this.padding = const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
  });

  /// Null greys the pill out (nothing playable).
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;
  final List<CollectionRound> rounds;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final gap = r(8);
    // With three round buttons the pills have little room: drop their icons so the labels
    // keep their size (two or fewer keep icon + label).
    final crowded = rounds.length > 2;
    final side = r(8);
    final iconSize = r(20);
    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            flex: 4,
            child: PrimaryButton(
              key: const Key('actionPlay'),
              label: 'Play',
              icon: crowded ? null : SereneIcons.play,
              iconSize: iconSize,
              sidePadding: side,
              expand: true,
              onPressed: onPlay,
            ),
          ),
          SizedBox(width: gap),
          Expanded(
            flex: 5,
            child: SecondaryButton(
              key: const Key('actionShuffle'),
              label: 'Shuffle',
              icon: crowded ? null : SereneIcons.shuffle,
              iconSize: iconSize,
              sidePadding: side,
              outlined: true,
              expand: true,
              onPressed: onShuffle,
            ),
          ),
          for (final b in rounds) ...[
            SizedBox(width: gap),
            IconCircleButton(
              key: b.key,
              icon: b.icon,
              amber: b.amber,
              // Drawn 40 dp with the 48 dp touch area (design defaults).
              tooltip: b.tooltip,
              semanticLabel: b.semanticLabel,
              onPressed: b.onPressed,
            ),
          ],
        ],
      ),
    );
  }
}
