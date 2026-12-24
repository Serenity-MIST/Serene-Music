/// Now Playing on a PC: the round cover with the song's ring around it, and the
/// words beside it. The ring is Serene's mark; here it can also be dragged.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player/player_providers.dart';
import '../../design/design.dart';
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/playing/calm_mode.dart';
import '../mobile/playing/covers.dart';
import '../mobile/playing/playing_backend.dart';
import '../mobile/playing/source_sheet.dart';
import 'pc_kit.dart';
import 'pc_lyrics.dart';
import 'pc_nav.dart';
import 'pc_songs.dart';

class PcNowPlaying extends ConsumerWidget {
  const PcNowPlaying({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(playerSnapshotProvider.select((s) => s.value?.track));
    ref.watch(coverLookReadyProvider);
    final nav = ref.read(pcNavProvider);
    final look = lookFor(t);
    return AnimatedContainer(
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 600),
      decoration: BoxDecoration(gradient: look.npGradient),
      child: LayoutBuilder(
        builder: (context, box) {
          // Without words the cover has the whole window.
          final words = t == null ? null : ref.watch(lyricsProvider(t.id)).value;
          final wide = box.maxWidth > px(900) && words != null && (words.synced.isNotEmpty || (words.plain?.trim().isNotEmpty ?? false));
          final size = math.min(box.maxHeight - px(230), box.maxWidth * (wide ? 0.36 : 0.6)).clamp(px(180), px(520));
          final cover = Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (t != null) ...[
                PcRing(
                  size: size,
                  child: CoverArt(image: imageForSize(context, t.artworkUrl, size * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: size - px(28), shadow: true),
                ),
                SizedBox(height: px(24)),
                Text(t.title, maxLines: 2, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: PcType.page.copyWith(fontSize: px(26))),
                SizedBox(height: px(4)),
                PcTap(
                  onTap: t.artists.isEmpty ? null : () => openTrackArtist(context, t),
                  child: Padding(padding: EdgeInsets.symmetric(horizontal: px(10), vertical: px(4)), child: Text(t.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row.copyWith(fontSize: px(15), color: SereneColors.ink80))),
                ),
              ] else
                const PcEmpty('Nothing playing', 'Double-click any song to start.'),
            ],
          );
          return Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(px(40), px(48), px(40), px(16)),
                  child: wide
                      ? Row(
                          children: [
                            Expanded(child: cover),
                            SizedBox(width: px(32)),
                            Expanded(
                              child: ShaderMask(
                                blendMode: BlendMode.dstIn,
                                shaderCallback: (r) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0x00FFFFFF), SereneColors.white, SereneColors.white, Color(0x00FFFFFF)], stops: [0, 0.1, 0.85, 1]).createShader(r),
                                child: PcLyrics(track: t, big: true),
                              ),
                            ),
                          ],
                        )
                      : Center(child: cover),
                ),
              ),
              Positioned(
                left: px(12),
                right: px(12),
                top: px(10),
                child: Row(
                  children: [
                    PcIcon(SereneIcons.chevronDown, name: 'Close Now Playing', keys: 'Esc', color: SereneColors.ink, onTap: () => nav.showNowPlaying(false)),
                    const Spacer(),
                    if (t != null) ...[
                      PcIcon(SereneIcons.calmWave, name: 'Calm mode', color: SereneColors.ink80, onTap: () => openCalm(context)),
                      PcIcon(SereneIcons.swap, name: 'Use another source', color: SereneColors.ink80, onTap: () => showSereneSheet<void>(context, builder: (_) => SourceSheet(track: t))),
                      Builder(
                        builder: (c) => PcIcon(SereneIcons.moreHorizontal, name: 'More', color: SereneColors.ink80, onTap: () {
                          final box = c.findRenderObject()! as RenderBox;
                          showSongMenu(context, ref, box.localToGlobal(Offset(0, box.size.height)), [t]);
                        }),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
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
          child: SizedBox.square(dimension: widget.size, child: CustomPaint(painter: _Ring(v, px(4)), child: Center(child: widget.child))),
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
    if (at > 0) canvas.drawPath(Path()..addArc(Rect.fromCircle(center: c, radius: r), -math.pi / 2, math.pi * 2 * at), paint..color = SereneColors.amber);
  }

  @override
  bool shouldRepaint(_Ring o) => o.at != at;
}
