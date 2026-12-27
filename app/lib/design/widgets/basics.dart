import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';

import '../desktop/pc_scene.dart';
import '../desktop/pc_theme.dart';
import '../../core/desktop/desktop.dart';
import '../cover_colors.dart';
import '../covers.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';
import 'package:serene_music/design/theme/skin.dart';
import 'package:serene_music/core/themes/theme_package.dart' show ThemeArt;
import 'package:serene_music/design/theme/theme_art.dart';

/// The exact layered cover for one of the old [SereneCovers] gradients, or null.
SereneCover? coverForGradient(Gradient g) {
  for (var i = 0; i < SereneCovers.all.length; i++) {
    if (identical(g, SereneCovers.all[i])) return SereneCover.values[i];
  }
  return null;
}

/// Round cover art. Covers are always circles (tokens.css `.cover`).
/// What fills the circle, first match wins: [image] (real art, decoded at the
/// size shown via [ResizeImage]; it fades in over 200 ms once its first frame is
/// ready, or shows at once, no fade, if it was already in memory; the old image
/// stays while a new one loads; with only [image] given the placeholder is a flat
/// disc in the cover's own colour ([placeholderColor], else the colours already read
/// for that image, else surface-2), never a grey flash or a made-up cover; on error
/// the placeholder stays), [color] (a flat disc such as the surface-2
/// folder or the amber 14% Downloaded songs disc), [cover] (a made-up cover drawn
/// exactly as the mockup CSS), or [gradient] (old stand-ins; the made-up ones are
/// swapped for their exact [SereneCover]). With none of those but a [title], a calm
/// colour disc picked from the title with its first letter (#151). Every cover has a
/// 1 px hairline ring in ink at 8% (#149). Nothing else is drawn on top unless [icon]
/// or [child] is given.
/// Sizes in the mockups: 88/96 rows, 120/170/200 tiles, 160 top result, 260 page
/// header and capsule, 760 Now Playing.
class CoverArt extends StatelessWidget {
  const CoverArt({
    super.key,
    this.image,
    this.gradient,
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
    this.title,
    this.placeholderColor,
    this.paused = false,
    this.semanticLabel,
  });

  final ImageProvider? image;

  /// An old stand-in gradient. Null means "not given": with nothing at all given (and
  /// no [title]) the Low Tide cover is the fallback. Passing `SereneCovers.lowTide`
  /// yourself counts as given, so it never turns into the letter disc.
  final Gradient? gradient;

  /// What a screen reader says for the cover (the album name). Null (default) hides the
  /// cover from screen readers: it is decoration next to the title that names it.
  final String? semanticLabel;
  final SereneCover? cover;
  final Color? color;
  final double size;

  /// The two-layer cover shadow (#148): a wide soft one plus a tight one close to
  /// the cover, both lightly tinted by the cover's colour. Off by default so long
  /// lists stay cheap; use it on big covers (headers, Now Playing).
  final bool shadow;

  /// With [shadow]: the music is paused, so both shadow layers soften.
  final bool paused;

  /// The cover's title. With no [image], [color], [cover], [icon] or custom
  /// [gradient], the cover becomes a colour disc picked from the title (the same
  /// title always gives the same colour) with its first letter in ink (#151).
  final String? title;

  /// What the disc behind a loading [image] is painted in (#147). Null: the colours
  /// already read for [image] by `sereneCoverColors`, else surface-2.
  final Color? placeholderColor;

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
    final given = gradient != null;
    final g = gradient ?? SereneCovers.lowTide;
    final c = cover ?? coverForGradient(g);
    final reduced = SereneMotion.reduced(context);
    final cached = image == null ? null : sereneCoverColorsCached(image!);
    final plain = color == null && cover == null && !given;
    final hasTitle = title?.trim().isNotEmpty ?? false;
    final titleDisc = image == null && plain && icon == null && hasTitle;
    // What fills the disc with no image showing (also the stand-in when an image fails).
    (Widget, Color?) standIn(bool disc) {
      if (disc) {
        final d = sereneTitleDiscColor(title!);
        return (_titleDisc(d, title!, size), d);
      }
      if (color != null) return (ColoredBox(color: color!), color);
      // The PC app has pictures of its own, in its own colour.
      if (c != null && isDesktop) return (PcSceneCover(c), PcTheme.worn.tone(0.2, 0.6));
      if (c != null && icon != null) {
        // An icon cover is a flat tint disc: the painted art (the north window, the
        // lantern glow) would sit behind the glyph and swallow it.
        return (ColoredBox(color: c.tint), c.tint);
      }
      if (c != null) return (CustomPaint(painter: CoverPainter(c)), c.tint);
      return (DecoratedBox(decoration: BoxDecoration(gradient: g)), null);
    }

    Widget fill;
    Color? shadowTint;
    if (image != null && plain) {
      // Real song, no painted cover asked for: a calm flat disc in the cover's own
      // colour (or surface-2 until it is known), never a fake cover or a grey flash.
      final p = placeholderColor ?? cached?.tint;
      fill = ColoredBox(color: p ?? (isDesktop ? Skin.or(PcTheme.worn.tone(0.115, 0.3), (s) => s.card2) : SereneColors.surface2));
      shadowTint = p;
    } else {
      final r = standIn(titleDisc);
      fill = r.$1;
      shadowTint = r.$2;
    }
    // On an image error: exactly what shows when there is no image.
    final errorFill = image == null ? null : standIn(plain && icon == null && hasTitle).$1;
    shadowTint ??= image != null ? (placeholderColor ?? cached?.tint) : null;
    Widget art = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(fit: StackFit.expand, children: [
          fill,
          if (image != null)
            Image(
              // A picture already sized for its place is not sized twice (Flutter refuses).
              image: image is ResizeImage ? image! : ResizeImage.resizeIfNeeded((size * MediaQuery.devicePixelRatioOf(context)).round(), null, image!),
              fit: BoxFit.cover,
              gaplessPlayback: true,
              errorBuilder: (_, _, _) => errorFill!,
              frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                // Already in Flutter's memory cache: show at once, no flicker.
                if (wasSynchronouslyLoaded) return child;
                return AnimatedOpacity(
                  opacity: frame == null ? 0 : 1,
                  duration: reduced ? SereneMotion.fast : SereneMotion.short,
                  curve: SereneMotion.enter,
                  child: child,
                );
              },
            ),
          // The hairline ring (#149): ink at 8%, painted inside the clip over the art,
          // so dark covers keep an edge. A border on the same stack: no extra layer.
          if (size > 350)
            const CustomPaint(painter: _BigHairline())
          else
            DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.fromBorderSide(BorderSide(color: SereneColors.fill))),
            ),
          if (icon != null) Center(child: sereneGlyph(icon, size: iconSize ?? size * 44 / 96, color: iconColor ?? (color == null && c != null ? SereneColors.ink : SereneColors.ink2))),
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
      if (ring != null) BoxShadow(color: SereneColors.on, spreadRadius: ring!),
      if (shadow) ...coverShadows(shadowTint, paused: paused),
    ];
    if (shadows.isNotEmpty) {
      art = DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: shadows), child: art);
    }
    final label = semanticLabel;
    art = label == null ? ExcludeSemantics(child: art) : Semantics(label: label, image: true, excludeSemantics: true, child: art);
    return SizedBox(width: size, height: size, child: art);
  }
}

/// A circle as two half circles. Flutter's OpenGL renderer draws a big circle's line
/// far too thick, or fills its whole square, on some graphics drivers; arcs come out right.
Path circleOfArcs(Rect r) => Path()
  ..addArc(r, 0, math.pi)
  ..addArc(r, math.pi, math.pi);

/// The hairline of a cover bigger than any phone shows (Now Playing on a PC).
class _BigHairline extends CustomPainter {
  const _BigHairline();
  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    circleOfArcs((Offset.zero & size).deflate(0.5)),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = SereneColors.fill,
  );
  @override
  bool shouldRepaint(_BigHairline oldDelegate) => false;
}

/// A title disc: the colour fill with the title's first letter in the middle.
Widget _titleDisc(Color disc, String title, double size) => Stack(fit: StackFit.expand, children: [
      ColoredBox(color: disc),
      Center(
        child: Text(
          sereneTitleInitial(title),
          maxLines: 1,
          textScaler: TextScaler.noScaling,
          style: SereneType.rowStrong.copyWith(fontSize: size * 0.44, height: 1, color: SereneColors.ink),
        ),
      ),
    ]);

/// The two-layer cover shadow (#148): a wide soft one (0 15 30) plus a tight one close
/// to the cover (0 3 6), both mixed a little with [tint] (the cover's colour) so they
/// are never pure black. [paused] softens both: weaker and a little tighter. Plain
/// `BoxShadow`s, no save layer.
List<BoxShadow> coverShadows(Color? tint, {bool paused = false}) {
  final base = tint == null ? const Color(0xFF000000) : Color.lerp(const Color(0xFF000000), tint, 0.45)!;
  final k = paused ? 0.5 : 1.0;
  final s = paused ? 0.75 : 1.0;
  return [
    BoxShadow(color: base.withValues(alpha: 0.42 * k), offset: Offset(0, 40 / 2.7 * s), blurRadius: 80 / 2.7 * s),
    BoxShadow(color: base.withValues(alpha: 0.34 * k), offset: Offset(0, 3 * s), blurRadius: 6 * s),
  ];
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
    this.color,
    this.trackColor,
    this.child,
  });
  final double progress; // 0..1
  final double size;
  final double stroke;

  /// Null: [SereneColors.on].
  final Color? color;
  final Color? trackColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _RingPainter(progress.clamp(0.0, 1.0), stroke, color ?? SereneColors.on, trackColor),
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
        decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.onSoft),
        child: SereneIcon(SereneIcons.downloadedArrowBold, size: size * 22 / 34, color: SereneColors.on),
      );
}

/// The amber "playing now" bars that replace a song's duration (board 05 `.eq`):
/// four round-capped 3/24 strokes at x 5, 10, 15, 20 standing on y 20, at rest
/// 8, 14, 10 and 5 high. While [animate] they rise and fall around those heights.
class NowPlayingBars extends StatefulWidget {
  const NowPlayingBars({super.key, this.animate = true, this.size = 40 / 2.7, this.color});
  final bool animate;
  final double size;

  /// Null: [SereneColors.on].
  final Color? color;
  @override
  State<NowPlayingBars> createState() => _NowPlayingBarsState();
}

class _NowPlayingBarsState extends State<NowPlayingBars> with SingleTickerProviderStateMixin {
  /// The PC moves them in steps: there every step draws the whole window again.
  static const _step = Duration(milliseconds: 125);
  Timer? _steps;

  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1200));
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(NowPlayingBars old) {
    super.didUpdateWidget(old);
    _sync();
  }

  bool get _moves => widget.animate && !SereneMotion.reduced(context);

  void _sync() {
    if (isDesktop) {
      // Not on a page under another one.
      if (!_moves || !TickerMode.valuesOf(context).enabled) {
        _steps?.cancel();
        _steps = null;
      } else {
        _steps ??= Timer.periodic(_step, (_) => _c.value = (_c.value + _step.inMilliseconds / 1200) % 1);
      }
    } else if (!_moves) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _steps?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => themeArt(ThemeArt.playing) != null ? ThemeOr(ThemeArt.playing, size: widget.size * 1.2, own: const SizedBox.shrink()) : SizedBox.square(
        dimension: widget.size,
        // Its own layer: the page round it is not painted again each frame.
        child: RepaintBoundary(
          child: AnimatedBuilder(
            animation: _c,
            builder: (_, _) => CustomPaint(painter: _BarsPainter(_moves ? _c.value : null, (widget.color ?? SereneColors.on))),
          ),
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
