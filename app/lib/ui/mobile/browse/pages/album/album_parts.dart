/// Album page pieces from the concept video's album.html: the song row (number,
/// title, artist, duration; no cover), the round heart / download buttons and the
/// Play / Shuffle pills.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../helpers.dart';
import '../../../../../core/player/player_providers.dart' show trackPreparerProvider;
import '../../download_activity.dart';
import '../../providers.dart';
import '../../selection/selection.dart' show songLongPress;
import '../../list_tools.dart' show durationText;
import '../../widgets.dart' show PlayingMark;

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
    final mark = downloadMarkFor(ref, track.id, isDl);
    Widget row = SerenePressable(
      button: false,
      scale: false,
      onTap: playable ? onPlay : null,
      onLongPress: () => songLongPress(context, ref, track, downloaded: isDl, offline: offline),
      child: ConstrainedBox(
        // A minimum, so the row grows with big text instead of its lines overlapping.
        constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
        child: Row(
          children: [
            SizedBox(
              width: dp(70),
              child: playing
                  ? const Align(alignment: Alignment.centerLeft, child: PlayingMark())
                  : Text('$number', style: SereneType.chip.copyWith(color: SereneColors.ink3, height: 1.21)),
            ),
            Expanded(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: dp(10)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: SereneType.row.copyWith(height: 1.21, color: playing ? SereneColors.amber : SereneColors.ink),
                    ),
                    Text(track.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.caption.copyWith(height: 1.21)),
                  ],
                ),
              ),
            ),
            SizedBox(width: dp(24)),
            if (mark.status != SereneDownloadStatus.none) ...[
              SereneDownloadMark(status: mark.status, progress: mark.progress),
              SizedBox(width: dp(16)),
            ],
            Text(durationText(track.durationMs), style: SereneType.chip.copyWith(color: SereneColors.ink2, height: 1.21)),
          ],
        ),
      ),
    );
    // A finger down gets the song ready before the tap finishes.
    if (playable) {
      row = Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => ref.read(trackPreparerProvider).touch(track.id),
        child: row,
      );
    }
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
      width: SereneFit.realDp(context, SereneSizes.iconButton),
      height: SereneFit.realDp(context, SereneSizes.iconButton),
      alignment: Alignment.center,
      child: SereneIcon(icon, size: SereneFit.realDp(context, SereneSizes.iconButtonGlyph), color: amber ? SereneColors.amber : SereneColors.ink2),
    ),
  );
}

/// Play (ink) and Shuffle (outline): the design pill, at least [width] wide, in the
/// system's sizes so it grows with big text instead of clipping.
class AlbumPill extends StatelessWidget {
  const AlbumPill({super.key, required this.label, required this.icon, required this.width, required this.onTap, this.primary = false, this.iconSize = 40});
  final String label;
  final SereneIconData icon;
  final double width;
  final VoidCallback? onTap;
  final bool primary;
  final double iconSize;
  @override
  Widget build(BuildContext context) => ConstrainedBox(
        constraints: BoxConstraints(minWidth: dp(width)),
        child: SerenePillButton(
          label: label,
          icon: icon,
          kind: primary ? ButtonKind.primary : ButtonKind.outline,
          onPressed: onTap,
        ),
      );
}
