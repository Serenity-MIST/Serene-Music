/// The small lyric preview under the cover (#42): the current line, and the
/// next one soft. It follows the song's position by itself, so the page
/// around it does not rebuild with every position update.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show Lyrics;
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/design/design.dart';

import 'lyrics_prefs.dart';
import 'playing_backend.dart';

/// True when [trackId] has time-synced lyrics and the preview is switched on.
final lyricsPeekAvailableProvider = Provider.autoDispose.family<bool, String>((ref, trackId) {
  if (!ref.watch(lyricsPreviewProvider)) return false;
  final l = ref.watch(lyricsProvider(trackId)).value;
  return l != null && !l.instrumental && l.synced.isNotEmpty;
});

/// Index of the line at the song position, with the song's offset applied.
/// Watches only a single int, so it changes only when the line does.
final _peekLineProvider = Provider.autoDispose.family<int?, String>((ref, trackId) {
  final l = ref.watch(lyricsProvider(trackId)).value;
  if (l == null || l.synced.isEmpty) return null;
  final offset = ref.watch(lyricsOffsetProvider(trackId));
  final backend = ref.read(playingBackendProvider);
  return ref.watch(playerSnapshotProvider.select((a) {
    final s = a.value;
    if (s == null) return null;
    return backend.lyricsLineAt(l, lyricsClock(s.position, offset));
  }));
});

/// The change between two lines: the old one fades out and floats up in the
/// first half, then the new one fades in from below in the second half, so the
/// two are never both visible at the same spot.
AnimatedSwitcherTransitionBuilder peekTransition(int? current) => (child, anim) {
      final incoming = child.key == ValueKey<int?>(current);
      // anim runs 0..1 for the new line and 1..0 for the old one.
      return AnimatedBuilder(
        animation: anim,
        child: child,
        builder: (context, child) {
          final v = Interval(0.5, 1, curve: Curves.easeOut).transform(anim.value);
          final dy = incoming ? (1 - v) * dp(14) : -(1 - v) * dp(14);
          return Opacity(
            key: ValueKey<String>(incoming ? 'peek-in' : 'peek-out'),
            opacity: v,
            child: Transform.translate(offset: Offset(0, dy), child: child),
          );
        },
      );
    };

class LyricsPeek extends ConsumerWidget {
  const LyricsPeek({super.key, required this.trackId, required this.onTap});
  final String trackId;

  /// Tapped: show the full lyrics view.
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Lyrics? l = ref.watch(lyricsProvider(trackId)).value;
    if (l == null || l.synced.isEmpty) return const SizedBox.shrink();
    final i = ref.watch(_peekLineProvider(trackId));
    String text(int k) => l.synced[k].text.isEmpty ? '…' : l.synced[k].text;
    final cur = i != null && i >= 0 ? i : null;
    final nextIndex = (cur ?? -1) + 1;
    final next = nextIndex < l.synced.length ? nextIndex : null;
    return Semantics(
      button: true,
      label: 'Open lyrics',
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedSwitcher(
          duration: SereneMotion.reduced(context) ? Duration.zero : SereneMotion.medium,
          switchInCurve: Curves.linear,
          switchOutCurve: Curves.linear,
          transitionBuilder: peekTransition(cur),
          child: Column(
            key: ValueKey<int?>(cur),
            mainAxisSize: MainAxisSize.min,
            children: [
              if (cur != null)
                Text(
                  text(cur),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SereneType.rowStrong.copyWith(color: SereneColors.ink),
                ),
              if (next != null) ...[
                SizedBox(height: dp(4)),
                Text(
                  text(next),
                  key: const ValueKey('peek-next'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SereneType.meta.copyWith(color: SereneColors.ink3),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
