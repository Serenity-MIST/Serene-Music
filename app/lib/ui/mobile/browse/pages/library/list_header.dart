/// Header for Liked songs, Downloaded songs and Folder pages, in the Playlist
/// page style: round back button top left, 260 cover centred with the cover
/// shadow, centred title, meta line, then Play and Shuffle pills.
library;

import 'package:flutter/material.dart';

import '../../../../../design/design.dart';

class ListHeader extends StatelessWidget {
  const ListHeader({
    super.key,
    required this.cover,
    required this.title,
    required this.meta,
    this.onPlay,
    this.onShuffle,
    this.showActions = true,
    this.titleKey,
    this.showBack = true,
  });

  /// Goes on the big title, so a collapsing top bar knows when it has scrolled away.
  final Key? titleKey;

  /// Off when the page has a top bar with its own Back button.
  final bool showBack;

  /// A 260 px round cover (the shadow is added here).
  final Widget cover;
  final String title;
  final String meta;
  final VoidCallback? onPlay;
  final VoidCallback? onShuffle;
  final bool showActions;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      SizedBox(
        height: dp(260),
        child: Stack(
          children: [
            Center(
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.cover),
                child: cover,
              ),
            ),
            if (showBack && Navigator.canPop(context))
              Positioned(
                left: SereneSpace.gutter,
                top: 0,
                child: IconCircleButton(
                  icon: SereneIcons.back,
                  iconColor: SereneColors.ink,
                  tooltip: 'Back',
                  onPressed: () => Navigator.maybePop(context),
                ),
              ),
          ],
        ),
      ),
      SizedBox(height: dp(22)),
      Padding(
        key: titleKey,
        padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
        child: Text(
          title,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: SereneType.title,
        ),
      ),
      SizedBox(height: dp(6)),
      Text(meta, textAlign: TextAlign.center, style: SereneType.meta),
      if (showActions) ...[
        SizedBox(height: dp(26)),
        Wrap(
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: dp(18),
          runSpacing: dp(18),
          children: [
            PrimaryButton(label: 'Play', icon: SereneIcons.play, onPressed: onPlay),
            SecondaryButton(label: 'Shuffle', icon: SereneIcons.shuffle, outlined: true, onPressed: onShuffle),
          ],
        ),
      ],
      SizedBox(height: dp(26)),
    ],
  );
}
