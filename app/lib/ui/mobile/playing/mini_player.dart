import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/state/library_changes_provider.dart' show likesChangedProvider;
import 'package:serene_music/design/design.dart';

import 'home_widget_sync.dart';
import 'now_playing.dart';
import 'covers.dart' show coverLookReadyProvider;
import '../browse/nav.dart' show openTrackArtist;
import 'parts.dart' show precacheNowPlayingCover, tenSecondMark, toggleLike;
import 'playing_backend.dart';

/// The device setting that switches the breathing glow on (a JSON bool).
const miniGlowSetting = 'mini_player_glow';

/// The mini player the shell puts above the nav. Hides when nothing plays.
/// Tap: the pill grows into Now Playing and the cover flies up. Swipe left
/// for next, right for previous. A sideways drag that starts on the cover
/// (inside its ring) scrubs through the song instead.
class PlayingMiniPlayer extends ConsumerStatefulWidget {
  const PlayingMiniPlayer({super.key});

  @override
  ConsumerState<PlayingMiniPlayer> createState() => _PlayingMiniPlayerState();
}

class _PlayingMiniPlayerState extends ConsumerState<PlayingMiniPlayer> with WidgetsBindingObserver {
  // Scrub state: null when not scrubbing.
  double? _scrub;
  double _scrubFrom = 0;
  double _dx = 0;
  // Holds the scrubbed spot until the player reports it, so the bar doesn't jump back.
  double? _held;
  // The track whose big cover was last pre-decoded.
  String? _warmed;
  // The 10 s mark the scrub is at, for a tick each time it changes.
  int? _mark;
  // The glow switch (#36), read from the device settings; refreshed on resume.
  bool _glow = false;
  // Colours for the glow, read once per cover so they stay the same.
  final _glowColors = <String, SereneCoverColors>{};
  String? _glowAsked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadGlow();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _loadGlow();
  }

  Future<void> _loadGlow() async {
    var on = false;
    try {
      final raw = await ref.read(playingBackendProvider).deviceSetting(miniGlowSetting);
      on = (raw ?? '').replaceAll('"', '').trim() == 'true';
    } catch (_) {}
    if (mounted && on != _glow) setState(() => _glow = on);
  }

  /// Stable colours for the glow of this cover (null until read, or without art).
  SereneCoverColors? _colorsFor(String key, ImageProvider? image) {
    if (!_glow || image == null) return null;
    final known = _glowColors[key];
    if (known != null) return known;
    if (_glowAsked != key) {
      _glowAsked = key;
      sereneCoverColors(image).then((c) {
        if (mounted) setState(() => _glowColors[key] = c);
      });
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(homeWidgetSyncProvider);
    ref.watch(coverLookReadyProvider);
    final s = ref.watch(playerSnapshotProvider).value;
    final t = s?.track;
    if (s == null || t == null) return const SizedBox.shrink();
    if (_warmed != t.artworkUrl) {
      _warmed = t.artworkUrl;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) precacheNowPlayingCover(context, t);
      });
    }
    final total = (s.duration ?? _songTime(t.durationMs?.toInt() ?? 0)).inMilliseconds;
    final backend = ref.read(playingBackendProvider);
    final live = total > 0 ? (s.position.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
    if (_held != null && (live - _held!).abs() < 0.01) _held = null;
    final shown = _scrub ?? _held ?? live;
    final image = coverImageFor(t);
    // Same heart as Now Playing: a like from anywhere refreshes it.
    ref.listen(likesChangedProvider, (_, _) => ref.invalidate(trackLikedProvider(t.id)));
    final liked = ref.watch(trackLikedProvider(t.id)).value ?? false;
    return Builder(builder: (context) {
      // The design MiniPlayer's geometry (68 dp pill, 52 dp cover inside a 60 dp
      // ring, 4 dp padding), in layout units for this phone.
      double r(double v) => SereneFit.realDp(context, v);
      final ring = r(SereneSizes.miniCover + 8);
      final coverZone = r(4) + ring; // the cover and its ring, from the left edge

      void open() {
        precacheNowPlayingCover(context, t);
        final box = context.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) {
          openNowPlaying(context);
          return;
        }
        final pill = box.localToGlobal(Offset.zero) & box.size;
        // The cover sits in the ring: 4 dp padding + 4 dp ring gap from the left,
        // centred up and down in the pill.
        final side = r(SereneSizes.miniCover);
        final cover = Rect.fromLTWH(pill.left + r(8), pill.top + (pill.height - side) / 2, side, side);
        openNowPlayingFrom(context, pill: pill, cover: cover);
      }

      MiniPlayer miniFor(bool waiting) => MiniPlayer(
        title: t.title,
        artist: waiting && _scrub == null
            ? waitingForNetworkText
            : _scrub == null
            ? t.artistDisplay
            : '${sereneDuration(_songTime((total * _scrub!).round()))} / ${sereneDuration(_songTime(total))}',
        image: image,
        cover: coverPaintFor(t),
        tint: lookFor(t).panel,
        progress: shown,
        playing: s.playing,
        onTap: open,
        onPlayPause: backend.playPause,
        onArtistTap: _scrub == null && !waiting ? () => openTrackArtist(context, t, root: true) : null,
        glow: _glow,
        glowColors: _colorsFor(t.artworkUrl ?? t.id, image),
        buffering: s.buffering || waiting,
        liked: liked,
        onLikedChanged: (_) => toggleLike(ref, t.id, liked),
      );

      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: (d) {
          _dx = 0;
          // Started on the cover: scrub. Anywhere else: swipe to skip.
          if (total > 0 && d.localPosition.dx < coverZone) {
            setState(() {
              _scrubFrom = live;
              _scrub = live;
              _mark = tenSecondMark(live, total);
            });
          }
        },
        onHorizontalDragUpdate: (d) {
          _dx += d.delta.dx;
          if (_scrub == null) return;
          final w = (context.findRenderObject() as RenderBox?)?.size.width ?? 1;
          final p = (_scrubFrom + _dx / w).clamp(0.0, 1.0);
          final m = tenSecondMark(p, total);
          if (m != _mark) {
            _mark = m;
            SereneHaptics.tick();
          }
          setState(() => _scrub = p);
        },
        onHorizontalDragEnd: (d) {
          final p = _scrub;
          if (p != null) {
            setState(() {
              _scrub = null;
              _held = p;
            });
            backend.seek(_songTime((total * p).round()));
            // A real two-second timer (until the player reports the spot), not an animation.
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
          value: sereneDuration(_songTime((total * shown).round())),
          child: WaitingForNetwork(builder: (context, waiting) => miniFor(waiting)),
        ),
      );
    });
  }
}

/// A spot in the song, from milliseconds (a position, not an animation time).
Duration _songTime(int ms) => Duration(microseconds: ms * Duration.microsecondsPerMillisecond);
