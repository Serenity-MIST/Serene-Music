import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../covers.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';

/// The exact layered cover for one of the old [SereneCovers] gradients, or null.
SereneCover? coverForGradient(Gradient g) {
  for (var i = 0; i < SereneCovers.all.length; i++) {
    if (identical(g, SereneCovers.all[i])) return SereneCover.values[i];
  }
  return null;
}

/// Round cover art. Covers are always circles (tokens.css `.cover`).
/// What fills the circle, first match wins: [image] (real art, decoded at the
/// size shown via [ResizeImage]; it fades in over 250 ms once its first frame is
/// ready, or shows at once, no fade, if it was already in memory; the old image
/// stays while a new one loads; with only [image] given the placeholder is a flat
/// surface-2 disc, never a made-up cover; on error the placeholder stays), [color] (a flat disc such as the surface-2
/// folder or the amber 14% Downloaded songs disc), [cover] (a made-up cover drawn
/// exactly as the mockup CSS), or [gradient] (old stand-ins; the made-up ones are
/// swapped for their exact [SereneCover]). Nothing is drawn on top unless [icon]
/// or [child] is given.
/// Sizes in the mockups: 88/96 rows, 120/170/200 tiles, 160 top result, 260 page
/// header and capsule, 760 Now Playing.
class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    this.image,
    this.gradient = SereneCovers.lowTide,
    this.cover,
    this.color,
    this.size = SereneSpace.rowCover,
    this.shadow = false,
    this.grey = false,
    this.icon,
    this.iconColor,
    this.iconSize,
    this.ring,
    this.child,
  });

  final ImageProvider? image;
  final Gradient gradient;
  final SereneCover? cover;
  final Color? color;
  final double size;

  /// Cover shadow 0 40 80 at 45% (the only shadow in the system).
  final bool shadow;

  /// Greyscale, for "can't play offline" (CSS `filter: grayscale(1)`).
  final bool grey;

  /// A [SereneIconData] (or, for now, an old Material IconData) drawn in the middle.
  final Object? icon;

  /// Icon colour; ink2 by default (the folder disc), amber for Downloaded songs.
  final Color? iconColor;

  /// Icon size; 44/96 of the cover by default, as in the list rows.
  final double? iconSize;

  /// Amber ring hugging the cover (CSS `box-shadow: 0 0 0 4px amber`): the song
  /// playing now. Pass the ring width (usually `dp(4)`).
  final double? ring;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final c = cover ?? coverForGradient(gradient);
    Widget fill;
    if (image != null && color == null && cover == null && identical(gradient, SereneCovers.lowTide)) {
      // Real song, no painted cover asked for: a calm flat disc, never a fake cover.
      fill = const ColoredBox(color: SereneColors.surface2);
    } else if (color != null) {
      fill = ColoredBox(color: color!);
    } else if (c != null) {
      fill = CustomPaint(painter: CoverPainter(c));
    } else {
      fill = DecoratedBox(decoration: BoxDecoration(gradient: gradient));
    }
    Widget art = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(fit: StackFit.expand, children: [
          fill,
          if (image != null)
            Image(
              image: ResizeImage.resizeIfNeeded((size * MediaQuery.devicePixelRatioOf(context)).round(), null, image!),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                // Already in Flutter's memory cache: show at once, no flicker.
                if (wasSynchronouslyLoaded) return child;
                return AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: const Duration(milliseconds: 250),
                  curve: SereneMotion.expoOut,
                  child: child,
                );
              },
            ),
          if (icon != null) Center(child: sereneGlyph(icon, size: iconSize ?? size * 44 / 96, color: iconColor ?? SereneColors.ink2)),
          if (child != null) Center(child: child),
        ]),
      ),
    );
    if (grey) {
      art = ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.2126, 0.7152, 0.0722, 0, 0, //
          0.2126, 0.7152, 0.0722, 0, 0,
          0.2126, 0.7152, 0.0722, 0, 0,
          0, 0, 0, 1, 0,
        ]),
        child: art,
      );
    }
    final shadows = <BoxShadow>[
      if (ring != null) BoxShadow(color: SereneColors.amber, spreadRadius: ring!),
      if (shadow) ...SereneShadows.cover,
    ];
    if (shadows.isNotEmpty) {
      art = DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: shadows), child: art);
    }
    return SizedBox(width: size, height: size, child: art);
  }
}

/// A ring drawn round something circular: Now Playing progress (10 px, radius 412),
/// mini player ring (4 px on a 92 circle over an ink 18% track), sleep timer, storage.
/// The stroke is centred on a circle inset by half the stroke, so the ring's outer
/// edge touches the box.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.progress,
    required this.size,
    this.stroke = SereneSpace.ringStroke,
    this.color = SereneColors.amber,
    this.trackColor,
    this.child,
  });
  final double progress; // 0..1
  final double size;
  final double stroke;
  final Color color;
  final Color? trackColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(progress.clamp(0.0, 1.0), stroke, color, trackColor),
          child: child == null ? null : Center(child: child),
        ),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.p, this.stroke, this.color, this.track);
  final double p, stroke;
  final Color color;
  final Color? track;
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset(stroke / 2, stroke / 2) & Size(size.width - stroke, size.height - stroke);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    if (track != null) canvas.drawArc(rect, 0, math.pi * 2, false, paint..color = track!);
    if (p > 0) canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * p, false, paint..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter o) => o.p != p || o.stroke != stroke || o.color != color || o.track != track;
}

/// The downloaded mark (board 05 `.dl`): a 34 px disc of amber at 18% with a 22 px
/// amber down arrow (stroke 3.2). Always just before the second line of anything
/// kept on the phone. The playlist banner uses it at 56 px with a 34 px arrow.
class DownloadedMark extends StatelessWidget {
  const DownloadedMark({super.key, this.size = SereneSpace.downloadedMark});
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amberSoft),
        child: SereneIcon(SereneIcons.downloadedArrowBold, size: size * 22 / 34, color: SereneColors.amber),
      );
}

/// The amber "playing now" bars that replace a song's duration (board 05 `.eq`):
/// four round-capped 3/24 strokes at x 5, 10, 15, 20 standing on y 20, at rest
/// 8, 14, 10 and 5 high. While [animate] they rise and fall around those heights.
class NowPlayingBars extends StatefulWidget {
  const NowPlayingBars({super.key, this.animate = true, this.size = 40 / 2.7, this.color = SereneColors.amber});
  final bool animate;
  final double size;
  final Color color;
  @override
  State<NowPlayingBars> createState() => _NowPlayingBarsState();
}

class _NowPlayingBarsState extends State<NowPlayingBars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat();
  }

  @override
  void didUpdateWidget(NowPlayingBars old) {
    super.didUpdateWidget(old);
    if (widget.animate && !_c.isAnimating) {
      _c.repeat();
    } else if (!widget.animate) {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (_, _) => CustomPaint(painter: _BarsPainter(widget.animate ? _c.value : null, widget.color)),
        ),
      );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.t, this.color);
  final double? t;
  final Color color;
  static const _rest = [8.0, 14.0, 10.0, 5.0];
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 24;
    final p = Paint()
      ..color = color
      ..strokeWidth = 3 * k
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 4; i++) {
      var h = _rest[i];
      if (t != null) h = 3 + 11 * (0.5 + 0.5 * math.sin((t! + i * 0.29) * math.pi * 2 + i));
      final x = (5 + 5 * i) * k;
      canvas.drawLine(Offset(x, 20 * k), Offset(x, (20 - h) * k), p);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter o) => o.t != t || o.color != color;
}
