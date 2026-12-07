/// Album page pieces from the concept video's album.html: the song row (number,
/// title, artist, duration; no cover), the round heart / download buttons and the
/// Play / Shuffle pills.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../actions.dart';
import '../../helpers.dart';
import '../../providers.dart';

/// One song: 100 px high. Number (30 px ink3, 40 wide), title 36 px at x+70,
/// artist 28 px ink2 below, duration 30 px ink2 on the right. Playing = amber title.
class AlbumTrackRow extends ConsumerWidget {
  const AlbumTrackRow({super.key, required this.track, required this.number, required this.onPlay});
  final Track track;
  final int number;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final playable = trackPlayable(track, dl, offline);
    final playing = ref.watch(nowPlayingIdProvider) == track.id;
    final isDl = dl.contains(track.id);
    Widget row = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: playable ? onPlay : null,
      onLongPress: () => showTrackMore(context, ref, track, downloaded: isDl, offline: offline),
      child: SizedBox(
        height: dp(100),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: dp(25),
              width: dp(40),
              child: Text(
                '$number',
                style: SereneType.chip.copyWith(color: SereneColors.ink3, height: 1.21),
              ),
            ),
            Positioned(
              left: dp(70),
              right: dp(150),
              top: dp(10),
              child: Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SereneType.row.copyWith(
                  height: 1.21,
                  color: playing ? SereneColors.amber : SereneColors.ink,
                ),
              ),
            ),
            Positioned(
              left: dp(70),
              right: dp(150),
              top: dp(58),
              child: Text(
                track.artistDisplay,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SereneType.caption.copyWith(height: 1.21),
              ),
            ),
            Positioned(
              right: 0,
              top: dp(25),
              child: Text(
                formatDuration(track.durationMs),
                style: SereneType.chip.copyWith(color: SereneColors.ink2, height: 1.21),
              ),
            ),
          ],
        ),
      ),
    );
    if (!playable) row = Opacity(opacity: 0.35, child: row);
    return Semantics(
      label: '${track.title}, ${track.artistDisplay}${playing ? ', now playing' : ''}',
      child: row,
    );
  }
}

/// 96 px round button, ink 8% (the heart and the download).
class AlbumRoundButton extends StatelessWidget {
  const AlbumRoundButton({super.key, required this.icon, required this.label, required this.onTap, this.amber = false});
  final SereneIconData icon;
  final String label;
  final VoidCallback? onTap;

  /// Amber glyph for "on" (saved / downloaded).
  final bool amber;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: PressableSurface(
      onTap: onTap,
      circle: true,
      color: SereneColors.fill,
      pressed: SereneColors.surface2,
      width: dp(96),
      height: dp(96),
      alignment: Alignment.center,
      child: SereneIcon(icon, size: dp(44), color: amber ? SereneColors.amber : SereneColors.ink2),
    ),
  );
}

/// Play (ink, 290 x 110) and Shuffle (outline, 320 x 110): 34 px bold, 14 px icon gap.
class AlbumPill extends StatelessWidget {
  const AlbumPill({super.key, required this.label, required this.icon, required this.width, required this.onTap, this.primary = false, this.iconSize = 40});
  final String label;
  final SereneIconData icon;
  final double width;
  final VoidCallback? onTap;
  final bool primary;
  final double iconSize;
  @override
  Widget build(BuildContext context) {
    final fg = primary ? SereneColors.ground : SereneColors.ink;
    Widget w = PressableSurface(
      onTap: onTap,
      color: primary ? SereneColors.ink : SereneColors.transparent,
      pressed: primary ? SereneColors.inkPressed : SereneColors.fillStrong,
      borderColor: primary ? null : SereneColors.outline,
      width: dp(width),
      height: SereneSpace.pillH,
      alignment: Alignment.center,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        SereneIcon(icon, size: dp(iconSize), color: fg),
        SizedBox(width: dp(14)),
        Text(label, style: SereneType.button.copyWith(color: fg)),
      ]),
    );
    if (onTap == null) w = Opacity(opacity: 0.35, child: w);
    return w;
  }
}
