import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/design/design.dart';

import 'now_playing.dart';
import 'covers.dart' show coverLookReadyProvider;
import '../browse/nav.dart' show openTrackArtist;
import 'playing_backend.dart';

/// The mini player the shell puts above the nav. Hides when nothing plays.
/// Tap: the pill grows into Now Playing and the cover flies up. Swipe left
/// for next, right for previous. A sideways drag that starts on the cover
/// (inside its ring) scrubs through the song instead.
class PlayingMiniPlayer extends ConsumerStatefulWidget {
  const PlayingMiniPlayer({super.key});

  @override
  ConsumerState<PlayingMiniPlayer> createState() => _PlayingMiniPlayerState();
}

class _PlayingMiniPlayerState extends ConsumerState<PlayingMiniPlayer> {
  // Scrub state: null when not scrubbing.
  double? _scrub;
  double _scrubFrom = 0;
  double _dx = 0;
  // Holds the scrubbed spot until the player reports it, so the bar doesn't jump back.
  double? _held;

  @override
  Widget build(BuildContext context) {
    ref.watch(coverLookReadyProvider);
    final s = ref.watch(playerSnapshotProvider).value;
    final t = s?.track;
    if (s == null || t == null) return const SizedBox.shrink();
    final total = (s.duration ?? Duration(milliseconds: t.durationMs?.toInt() ?? 0)).inMilliseconds;
    final backend = ref.read(playingBackendProvider);
    final live = total > 0 ? (s.position.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
    if (_held != null && (live - _held!).abs() < 0.01) _held = null;
    final shown = _scrub ?? _held ?? live;
    return Builder(builder: (context) {
      void open() {
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) {
          openNowPlaying(context);
          return;
        }
        final pill = box.localToGlobal(Offset.zero) & box.size;
        // tokens.css `.mini .cover`: 80 px at (20, 20) inside the 120 px pill.
        final unit = box.size.height / 120;
        final cover = Rect.fromLTWH(pill.left + 20 * unit, pill.top + 20 * unit, 80 * unit, 80 * unit);
        openNowPlayingFrom(context, pill: pill, cover: cover);
      }

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) {
          final box = context.findRenderObject() as RenderBox?;
          final h = box?.size.height ?? 0;
          _dx = 0;
          // Started on the cover: scrub. Anywhere else: swipe to skip.
          if (total > 0 && d.localPosition.dx < h) {
            setState(() {
              _scrubFrom = live;
              _scrub = live;
            });
          }
        },
        onHorizontalDragUpdate: (d) {
          _dx += d.delta.dx;
          if (_scrub == null) return;
          final w = (context.findRenderObject() as RenderBox?)?.size.width ?? 1;
          setState(() => _scrub = (_scrubFrom + _dx / w).clamp(0.0, 1.0));
        },
        onHorizontalDragEnd: (d) {
          final p = _scrub;
          if (p != null) {
            setState(() {
              _scrub = null;
              _held = p;
            });
            backend.seek(Duration(milliseconds: (total * p).round()));
            Future<void>.delayed(const Duration(seconds: 2), () {
              if (mounted && _held != null) setState(() => _held = null);
            });
            return;
          }
          final v = d.primaryVelocity ?? 0;
          if (v < -300) backend.next();
          if (v > 300) backend.previous();
        },
        onHorizontalDragCancel: () => setState(() => _scrub = null),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) < -300) open();
        },
        child: Semantics(
          slider: true,
          label: 'Seek',
          value: formatClock(Duration(milliseconds: (total * shown).round())),
          child: MiniPlayer(
            title: t.title,
            artist: _scrub == null
                ? t.artistDisplay
                : '${formatClock(Duration(milliseconds: (total * _scrub!).round()))} / ${formatClock(Duration(milliseconds: total))}',
            image: coverImageFor(t),
            cover: coverPaintFor(t),
            tint: lookFor(t).panel,
            progress: shown,
            playing: s.playing,
            onTap: open,
            onPlayPause: backend.playPause,
            onArtistTap: _scrub == null ? () => openTrackArtist(context, t, root: true) : null,
          ),
        ),
      );
    });
  }
}
