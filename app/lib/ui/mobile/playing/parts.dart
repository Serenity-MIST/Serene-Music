/// Small pieces shared by the Playing screens.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show RepeatMode;
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';

import 'icons.dart';
import 'playing_backend.dart';

/// Latest snapshot or an empty one.
PlayerSnapshot snapshotOf(WidgetRef ref) =>
    ref.watch(playerSnapshotProvider).value ?? const PlayerSnapshot();

/// Song length from the snapshot, else from the track.
Duration? durationOf(PlayerSnapshot s) =>
    s.duration ?? (s.track?.durationMs == null ? null : Duration(milliseconds: s.track!.durationMs!.toInt()));

/// 0..1 through the song.
double progressOf(PlayerSnapshot s) {
  final total = durationOf(s)?.inMilliseconds ?? 0;
  return total > 0 ? (s.position.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
}

/// Heart button; amber when liked.
class LikeButton extends ConsumerWidget {
  const LikeButton({super.key, required this.trackId, this.size});
  final String trackId;
  final double? size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(trackLikedProvider(trackId)).value ?? false;
    final s = size ?? SereneSpace.roundBtn;
    return Semantics(
      button: true,
      label: liked ? 'Unlike' : 'Like',
      child: PressableSurface(
        circle: true,
        width: s,
        height: s,
        alignment: Alignment.center,
        color: SereneColors.fill,
        onTap: () => toggleLike(ref, trackId, liked),
        child: PIcon(liked ? PIcons.heartFilled : PIcons.heart, size: s * 0.42, color: liked ? SereneColors.amber : SereneColors.ink2),
      ),
    );
  }
}

Future<void> toggleLike(WidgetRef ref, String trackId, bool liked) async {
  await ref.read(playingBackendProvider).setLiked(trackId, !liked);
  ref.invalidate(trackLikedProvider(trackId));
}

/// Mockup icon for the repeat mode.
Object repeatSvg(RepeatMode m) => m == RepeatMode.one ? PIcons.repeatOne : PIcons.repeat;

/// "Downloaded", "On this phone" or "Streaming" in small text.
class OriginLine extends ConsumerWidget {
  const OriginLine({super.key, required this.snapshot, this.style});
  final PlayerSnapshot snapshot;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = snapshot.track;
    if (t == null) return const SizedBox.shrink();
    final downloaded = ref.watch(trackDownloadedProvider(t.id)).value ?? false;
    final text = snapshot.buffering
        ? 'Buffering'
        : t.isLocal
            ? 'On this phone'
            : downloaded
                ? 'Downloaded, plays offline'
                : 'Streaming';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (downloaded && !snapshot.buffering) ...[
        const DownloadedMark(),
        SizedBox(width: dp(12)),
      ],
      Text(text, style: style ?? SereneType.caption),
    ]);
  }
}

/// Gentle one-line error.
class GentleError extends StatelessWidget {
  const GentleError(this.message, {super.key, this.big = false});
  final String message;
  final bool big;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        PIcon(PIcons.info, size: dp(big ? 48 : 38), color: SereneColors.ink2),
        SizedBox(width: dp(14)),
        Flexible(
          child: Text(message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: big ? SereneType.row.copyWith(color: SereneColors.ink2) : SereneType.meta),
        ),
      ]);
}

/// The mockups' progress ring: track at ink 14 %, amber arc from 12 o'clock
/// with round caps. [radius] is the circle the stroke is centred on.
class RingPainter extends CustomPainter {
  RingPainter({required this.progress, required this.radius, required this.stroke, this.track = SereneColors.ink14, this.opacity = 1, this.knob = 0});
  final double progress, radius, stroke, opacity;

  /// Diameter of the ink knob drawn at the arc end while seeking (0 = none).
  final double knob;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    if (opacity <= 0) return;
    final c = size.center(Offset.zero);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track.withValues(alpha: track.a * opacity);
    canvas.drawCircle(c, radius, p);
    if (progress <= 0) return;
    p
      ..color = SereneColors.amber.withValues(alpha: opacity)
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCircle(center: c, radius: radius), -math.pi / 2, 2 * math.pi * progress.clamp(0.0, 1.0), false, p);
    if (knob > 0) {
      final a = -math.pi / 2 + 2 * math.pi * progress.clamp(0.0, 1.0);
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * radius, knob / 2, Paint()..color = SereneColors.ink.withValues(alpha: opacity));
    }
  }

  @override
  bool shouldRepaint(RingPainter old) =>
      old.progress != progress || old.radius != radius || old.stroke != stroke || old.opacity != opacity || old.track != track || old.knob != knob;
}

/// Round cover inside the amber progress ring. [size] is the ring's box;
/// the cover is [coverFraction] of it (Now Playing 760/844, Car 580/660).
class RingCover extends StatelessWidget {
  const RingCover({super.key, required this.snapshot, required this.size, this.stroke = SereneSpace.ringStroke, this.coverFraction = 760 / 844, this.radiusFraction = 412 / 844, this.shadow = const [BoxShadow(color: Color(0x73000000), offset: Offset(0, 40 / 2.7), blurRadius: 80 / 2.7)]});
  final PlayerSnapshot snapshot;
  final double size;
  final double stroke;
  final double coverFraction;
  final double radiusFraction;
  final List<BoxShadow> shadow;

  @override
  Widget build(BuildContext context) {
    final t = snapshot.track;
    final cover = size * coverFraction;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: RingPainter(progress: progressOf(snapshot), radius: size * radiusFraction, stroke: stroke),
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: shadow),
            child: CoverArt(
              image: t == null ? null : coverImageFor(t),
              cover: coverPaintFor(t),
              size: cover,
            ),
          ),
        ),
      ),
    );
  }
}

/// Seek by touching the progress ring: drag round it (or tap a point on it).
/// Only a band around the ring takes touches, so the cover's middle and the
/// rest of the page keep their own gestures. Reports 0..1 from 12 o'clock.
class RingSeek extends StatefulWidget {
  const RingSeek({super.key, required this.radius, required this.band, required this.onChanged, required this.onEnd, this.enabled = true});

  /// Ring radius inside this box (the box is square, ring centred).
  final double radius;

  /// How far inside/outside the ring a touch still counts.
  final (double inner, double outer) band;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onEnd;
  final bool enabled;

  @override
  State<RingSeek> createState() => _RingSeekState();
}

class _RingSeekState extends State<RingSeek> {
  double? _last;

  double _at(Offset local, Size size) {
    final v = local - size.center(Offset.zero);
    var p = (math.atan2(v.dx, -v.dy) / (2 * math.pi)) % 1.0;
    // Don't wrap round 12 o'clock mid-drag: stick to the end you came from.
    final last = _last;
    if (last != null && (p - last).abs() > 0.5) p = last > 0.5 ? 1.0 : 0.0;
    return _last = p;
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.expand();
    return LayoutBuilder(builder: (context, c) {
      final size = c.biggest;
      void move(Offset o) => widget.onChanged(_at(o, size));
      void end() {
        final p = _last;
        _last = null;
        if (p != null) widget.onEnd(p);
      }

      return _AnnulusHit(
        radius: widget.radius,
        band: widget.band,
        child: Semantics(
          slider: true,
          label: 'Seek',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => move(d.localPosition),
            onTapUp: (_) => end(),
            onTapCancel: () => _last = null,
            // Vertical and horizontal drags (not pan: Flutter ignores pan when
            // both exist). The vertical one must win against the page's
            // swipe-down.
            onVerticalDragStart: (d) => move(d.localPosition),
            onVerticalDragUpdate: (d) => move(d.localPosition),
            onVerticalDragEnd: (_) => end(),
            onVerticalDragCancel: () => _last = null,
            onHorizontalDragStart: (d) => move(d.localPosition),
            onHorizontalDragUpdate: (d) => move(d.localPosition),
            onHorizontalDragEnd: (_) => end(),
            onHorizontalDragCancel: () => _last = null,
            child: const SizedBox.expand(),
          ),
        ),
      );
    });
  }
}

class _AnnulusHit extends SingleChildRenderObjectWidget {
  const _AnnulusHit({required this.radius, required this.band, super.child});
  final double radius;
  final (double, double) band;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderAnnulusHit(radius, band);
  @override
  void updateRenderObject(BuildContext context, _RenderAnnulusHit r) => r
    ..radius = radius
    ..band = band;
}

class _RenderAnnulusHit extends RenderProxyBox {
  _RenderAnnulusHit(this.radius, this.band);
  double radius;
  (double, double) band;
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final d = (position - size.center(Offset.zero)).distance;
    if (d < radius - band.$1 || d > radius + band.$2) return false;
    return super.hitTest(result, position: position);
  }
}
