/// Now Playing on a PC: the round cover with the song's ring around it, and the
/// words beside it. The ring is Serene's mark; here it can also be dragged.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart' show Track;
import '../../core/player/player_providers.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart' show toggleLike;
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/providers.dart';
import '../mobile/playing/calm_mode.dart';
import '../mobile/playing/bookmarks.dart' show bookmarksProvider;
import '../mobile/playing/lyrics_prefs.dart' show coverSpinProvider, movingBackgroundProvider;
import '../mobile/playing/playing_backend.dart';
import '../mobile/playing/source_sheet.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_lyrics.dart';
import 'pc_song_extras.dart';
import 'pc_panel.dart';
import 'pc_songs.dart';
import 'pc_icons.dart';

enum _Tab { lyrics, next, about }

class PcNowPlaying extends ConsumerStatefulWidget {
  const PcNowPlaying({super.key});
  @override
  ConsumerState<PcNowPlaying> createState() => _PcNowPlayingState();
}

class _PcNowPlayingState extends ConsumerState<PcNowPlaying> {
  /// Null until you pick: the lyrics, or what is next when there are none.
  _Tab? _picked;

  @override
  Widget build(BuildContext context) {
    final t = ref.watch(playerSnapshotProvider.select((s) => s.value?.track));
    if (t == null) return const Center(child: PcEmpty('Nothing playing', 'Double-click any song to start.'));
    final liked = ref.watch(likedIdsProvider).value?.contains(t.id) ?? false;
    final words = ref.watch(lyricsProvider(t.id));
    // Loaded for the menu, which can't wait.
    ref.watch(bookmarksProvider(t.id));
    final has = words.isLoading || (words.value != null && (words.value!.synced.isNotEmpty || (words.value!.plain?.trim().isNotEmpty ?? false)));
    final tab = _picked ?? (has ? _Tab.lyrics : _Tab.next);
    final page = LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth > px(900);
        final size = math.min(box.maxHeight - px(140), wide ? box.maxWidth * 0.36 : box.maxWidth * 0.6).clamp(px(180), px(620));
        final cover = Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            PcRing(
              size: size,
              child: _Spin(child: CoverArt(image: imageForSize(context, t.artworkUrl, size * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: size - px(28))),
            ),
            SizedBox(height: px(24)),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: math.max(size, px(320))),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.page.copyWith(fontSize: px(28))),
                        PcTap(
                          onTap: t.artists.isEmpty ? null : () => openTrackArtist(context, t),
                          link: true,
                          hover: SereneColors.transparent,
                          builder: (context, active, _) => Text(
                            [t.artistDisplay, if (t.albumTitle?.isNotEmpty ?? false) t.albumTitle!].join(', '),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: PcType.row.copyWith(color: SereneColors.ink80, decoration: active && t.artists.isNotEmpty ? TextDecoration.underline : null, decorationColor: SereneColors.ink80),
                          ),
                          child: const SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: px(18)),
                  PcIcon(liked ? PcIcons.liked : SereneIcons.heart, name: liked ? 'Remove from Liked Songs' : 'Add to Liked Songs', keys: 'Ctrl+L', glyph: 18, on: liked, color: SereneColors.ink, onTap: () => toggleLike(ref, t, !liked)),
                  if (!t.isLocal) PcIcon(SereneIcons.swap, name: 'Wrong song or bad sound? Use another source', color: SereneColors.ink, onTap: () => showSereneSheet<void>(context, builder: (_) => SourceSheet(track: t))),
                  PcIcon(SereneIcons.calmWave, name: 'Calm mode', color: SereneColors.ink, onTap: () => openCalm(context)),
                  Builder(
                    builder: (c) => PcIcon(SereneIcons.moreHorizontal, name: 'More', color: SereneColors.ink, onTap: () {
                      final box = c.findRenderObject()! as RenderBox;
                      showSongMenu(context, ref, box.localToGlobal(Offset(0, box.size.height)), [t], extra: playingExtras(context, ref, t));
                    }),
                  ),
                ],
              ),
            ),
          ],
        );
        if (!wide) return Center(child: cover);
        return Padding(
          padding: EdgeInsets.fromLTRB(px(40), px(20), px(40), 0),
          child: Row(
            children: [
              Expanded(flex: 10, child: cover),
              SizedBox(width: px(40)),
              Expanded(
                flex: 10,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PcTabs<_Tab>(tabs: const [(_Tab.lyrics, 'Lyrics'), (_Tab.next, 'Up next'), (_Tab.about, 'About this song')], selected: tab, onChanged: (v) => setState(() => _picked = v), line: false),
                    SizedBox(height: px(8)),
                    Expanded(
                      child: switch (tab) {
                        _Tab.lyrics => ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00FFFFFF), SereneColors.white, SereneColors.white, Color(0x00FFFFFF)], stops: [0, 0.04, 0.88, 1]).createShader(r),
                          child: PcLyrics(track: t, big: true),
                        ),
                        _Tab.next => const PcQueue(),
                        _Tab.about => _About(t),
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
    if (!ref.watch(movingBackgroundProvider)) return page;
    return Stack(children: [Positioned.fill(child: RepaintBoundary(child: _Colours(t))), Positioned.fill(child: page)]);
  }
}

/// The app's colour moving behind the page (off unless you ask for it).
class _Colours extends ConsumerWidget {
  const _Colours(this.t);
  final Track t;
  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      SereneAmbience(colors: SereneCoverColors(tint: PcTones.wash, accent: PcTheme.now.value.accent, accent2: PcTheme.now.value.near(24, 0.55)), playing: ref.watch(isPlayingProvider), moving: !MediaQuery.disableAnimationsOf(context), bpm: t.bpm);
}

/// Turns the cover like a record while music plays (off unless you ask for it).
class _Spin extends ConsumerStatefulWidget {
  const _Spin({required this.child});
  final Widget child;
  @override
  ConsumerState<_Spin> createState() => _SpinState();
}

class _SpinState extends ConsumerState<_Spin> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(seconds: 24));

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(coverSpinProvider)) return widget.child;
    final go = ref.watch(isPlayingProvider) && !MediaQuery.disableAnimationsOf(context);
    if (go && !_turn.isAnimating) _turn.repeat();
    if (!go && _turn.isAnimating) _turn.stop();
    return RotationTransition(turns: _turn, child: RepaintBoundary(child: widget.child));
  }
}

/// What is known about the song, and who made it.
class _About extends ConsumerWidget {
  const _About(this.t);
  final Track t;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final credits = ref.watch(creditsProvider(t.id)).value ?? t.credits;
    final saved = ref.watch(downloadedIdsProvider).value?.contains(t.id) ?? false;
    final by = <String, List<String>>{};
    for (final c in credits) {
      final names = by.putIfAbsent(c.role, () => []);
      if (!names.contains(c.name)) names.add(c.name);
    }
    final facts = <(String, String)>[
      if (t.albumTitle?.isNotEmpty ?? false) ('Album', t.albumTitle!),
      ('Artist', t.artistDisplay),
      if (t.releaseDate?.isNotEmpty ?? false) ('Released', t.releaseDate!.split('-').first),
      if (t.genres.isNotEmpty) ('Genre', t.genres.take(3).join(', ')),
      if (t.durationMs != null) ('Length', formatDuration(t.durationMs)),
      if (t.bpm != null) ('Tempo', '${t.bpm} beats a minute'),
      ('Plays from', t.isLocal ? 'A file on this PC' : saved ? 'This PC, downloaded' : 'Your sources'),
      for (final e in by.entries) (e.key.isEmpty ? 'Credit' : e.key[0].toUpperCase() + e.key.substring(1), e.value.join(', ')),
    ];
    return PcScroll(builder: (context, scroll) => ListView(controller: scroll, 
      padding: EdgeInsets.fromLTRB(px(10), px(8), px(10), px(24)),
      children: [
        for (final (what, value) in facts)
          Padding(
            padding: EdgeInsets.symmetric(vertical: px(7)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: px(130), child: Text(what, style: PcType.cell.copyWith(color: SereneColors.ink80))),
                Expanded(child: Text(value, style: PcType.row)),
              ],
            ),
          ),
      ],
    ));
  }
}

/// How far round the ring a point is, 0 to 1 from the top, clockwise.
double ringPlace(Offset p, double size) {
  final c = p - Offset(size / 2, size / 2);
  final a = math.atan2(c.dx, -c.dy) / (2 * math.pi);
  return a < 0 ? a + 1 : a;
}

/// The song's progress as a ring. Click or drag it to move in the song.
class PcRing extends ConsumerStatefulWidget {
  const PcRing({super.key, required this.size, required this.child});
  final double size;
  final Widget child;
  @override
  ConsumerState<PcRing> createState() => _PcRingState();
}

class _PcRingState extends ConsumerState<PcRing> {
  double? _drag;

  bool _onRing(Offset p) => (p - Offset(widget.size / 2, widget.size / 2)).distance > widget.size / 2 - px(18);

  void _seek(int total) {
    final d = _drag;
    if (d == null) return;
    ref.read(playingBackendProvider).seek(Duration(milliseconds: (total * d).round()));
    Future<void>.delayed(const Duration(milliseconds: 600), () {
      if (mounted) setState(() => _drag = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final (at, total) = ref.watch(playerSnapshotProvider.select((s) => ((s.value?.position.inMilliseconds ?? 0) ~/ 500 * 500, s.value?.duration?.inMilliseconds ?? s.value?.track?.durationMs ?? 0)));
    final v = _drag ?? (total == 0 ? 0.0 : (at / total).clamp(0.0, 1.0));
    // The line in the bar below does the same for the keyboard and screen readers.
    return ExcludeSemantics(
      child: MouseRegion(
        cursor: total == 0 ? MouseCursor.defer : SystemMouseCursors.click,
        child: GestureDetector(
          onTapUp: total == 0
              ? null
              : (d) {
                  if (!_onRing(d.localPosition)) return;
                  setState(() => _drag = ringPlace(d.localPosition, widget.size));
                  _seek(total);
                },
          onPanStart: total == 0
              ? null
              : (d) {
                  if (_onRing(d.localPosition)) setState(() => _drag = ringPlace(d.localPosition, widget.size));
                },
          onPanUpdate: (d) {
            if (_drag != null) setState(() => _drag = ringPlace(d.localPosition, widget.size));
          },
          onPanEnd: (_) => _seek(total),
          child: SizedBox.square(dimension: widget.size, child: CustomPaint(painter: _Ring(v, px(4)), child: Center(
            child: Stack(
              alignment: Alignment.center,
              children: [
                widget.child,
                // Where letting go would put you.
                if (_drag case final d?)
                  Container(
                    padding: EdgeInsets.symmetric(horizontal: px(14), vertical: px(8)),
                    decoration: BoxDecoration(color: PcColors.flyout, borderRadius: PcRadius.group),
                    child: Text(formatClock(Duration(milliseconds: (total * d).round())), style: PcType.page.tabular),
                  ),
              ],
            ),
          ))),
        ),
      ),
    );
  }
}

class _Ring extends CustomPainter {
  _Ring(this.at, this.stroke);
  final double at, stroke;
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = (size.width - stroke) / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(circleOfArcs(Rect.fromCircle(center: c, radius: r)), paint..color = SereneColors.ringTrack);
    if (at > 0) canvas.drawPath(Path()..addArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, math.pi * 2 * at), paint..color = SereneColors.on);
  }

  @override
  bool shouldRepaint(_Ring o) => o.at != at;
}
