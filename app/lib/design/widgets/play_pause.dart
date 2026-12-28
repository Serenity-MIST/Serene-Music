// The play / pause morph and the big play disc (research #120, #121).
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../fit.dart';
import '../tokens.dart';
import 'pressable.dart';

/// The solid play triangle that bends into the two pause bars (and back) in one
/// 200 ms ([SereneMotion.short]) movement on the move curve, not an icon swap.
///
/// It is drawn as one path (two quads whose corners are lerped) on the same 24 x 24
/// grid as the solid `play` and `pause` SVGs, so at rest it looks identical to them.
/// With "remove animations" on, it swaps instantly.
///
/// ```dart
/// SerenePlayPauseIcon(playing: isPlaying, size: 28, color: SereneColors.ink)
/// ```
class SerenePlayPauseIcon extends StatefulWidget {
  const SerenePlayPauseIcon({super.key, required this.playing, this.size = 24, this._color});

  /// True shows the pause bars (the song is playing); false shows the play triangle.
  final bool playing;
  final double size;
  final Color? _color;
  Color get color => _color ?? SereneColors.ink;

  static const Duration duration = SereneMotion.short;

  @override
  State<SerenePlayPauseIcon> createState() => _SerenePlayPauseIconState();
}

class _SerenePlayPauseIconState extends State<SerenePlayPauseIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: SerenePlayPauseIcon.duration, value: widget.playing ? 1 : 0);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SerenePlayPauseIcon old) {
    super.didUpdateWidget(old);
    if (widget.playing == old.playing) return;
    if (SereneMotion.reduced(context)) {
      _c.value = widget.playing ? 1 : 0;
    } else {
      _c.animateTo(widget.playing ? 1 : 0);
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: widget.size,
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) => CustomPaint(
            key: const Key('serenePlayPausePaint'),
            painter: PlayPausePainter(SereneMotion.move.transform(_c.value), widget.color),
          ),
        ),
      );
}

/// Paints the morph. [t] 0 is the play triangle, 1 is the pause bars; the caller
/// applies the curve.
class PlayPausePainter extends CustomPainter {
  const PlayPausePainter(this.t, this.color);
  final double t;
  final Color color;

  // Two clockwise quads on the 24 x 24 grid. The play pair abuts at x = 13.5, so the
  // two together are exactly the SVG triangle (7,4) (20,12) (7,20); the pause pair is
  // the SVG bars (x 7..10.5 and 13.5..17, y 4..20). Corner i of a play quad becomes
  // corner i of the same bar.
  static const _playLeft = [Offset(7, 4), Offset(13.5, 8.3077), Offset(13.5, 15.6923), Offset(7, 20)];
  static const _pauseLeft = [Offset(7, 4), Offset(10.5, 4), Offset(10.5, 20), Offset(7, 20)];
  static const _playRight = [Offset(13.5, 8.3077), Offset(20, 12), Offset(20, 12), Offset(13.5, 15.6923)];
  static const _pauseRight = [Offset(13.5, 4), Offset(17, 4), Offset(17, 20), Offset(13.5, 20)];

  /// The path at [t], on the 24 x 24 grid scaled to [size].
  static Path pathFor(double t, Size size) {
    final k = size.shortestSide / 24;
    final path = Path();
    void quad(List<Offset> a, List<Offset> b) {
      for (var i = 0; i < 4; i++) {
        final p = Offset.lerp(a[i], b[i], t)! * k;
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
      path.close();
    }

    quad(_playLeft, _pauseLeft);
    quad(_playRight, _pauseRight);
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawPath(pathFor(t, size), Paint()..color = color..isAntiAlias = true);
  }

  @override
  bool shouldRepaint(PlayPausePainter old) => old.t != t || old.color != color;
}

/// The big play button: an ink disc with a ground [SerenePlayPauseIcon] at 46% of the
/// disc (the same look as `PlayDisc`), the press depth of [SerenePressable], and an
/// optional buffering arc.
///
/// **Buffering (#121):** while [buffering] is true for longer than [bufferingDelay]
/// (300 ms, so a quick start never flashes it) a thin amber arc fades in just outside
/// the disc and turns round it; it fades out when buffering ends. With "remove
/// animations" on the arc shows still, without turning. The arc is drawn outside the
/// disc, so leave about 5 dp of room round it.
///
/// [size] is in layout units and defaults to 56 real dp. The touch target is at
/// least 48 real dp.
///
/// ```dart
/// SerenePlayPauseButton(playing: p.isPlaying, buffering: p.isBuffering, onPressed: p.toggle)
/// ```
class SerenePlayPauseButton extends StatefulWidget {
  const SerenePlayPauseButton({
    super.key,
    required this.playing,
    this.onPressed,
    this.size,
    this.buffering = false,
    this.bufferingDelay = SereneMotion.medium,
  });

  final bool playing;
  final VoidCallback? onPressed;
  final double? size;
  final bool buffering;

  /// How long buffering must last before the arc shows.
  final Duration bufferingDelay;

  /// One turn of the arc.
  static const Duration spinDuration = Duration(milliseconds: 1000);

  @override
  State<SerenePlayPauseButton> createState() => _SerenePlayPauseButtonState();
}

class _SerenePlayPauseButtonState extends State<SerenePlayPauseButton> with TickerProviderStateMixin {
  late final AnimationController _arc = AnimationController(vsync: this, duration: SereneMotion.fast, reverseDuration: SereneMotion.leaveFor(SereneMotion.fast));
  late final AnimationController _spin = AnimationController(vsync: this, duration: SerenePlayPauseButton.spinDuration);
  Timer? _delay;

  @override
  void initState() {
    super.initState();
    // The turning stops the moment the arc has faded out.
    _arc.addStatusListener((status) {
      if (status == AnimationStatus.dismissed) _spin.stop();
    });
    if (widget.buffering) _wait();
  }

  @override
  void didUpdateWidget(SerenePlayPauseButton old) {
    super.didUpdateWidget(old);
    if (widget.buffering == old.buffering) return;
    if (widget.buffering) {
      _wait();
    } else {
      _delay?.cancel();
      _hide();
    }
  }

  @override
  void dispose() {
    _delay?.cancel();
    _arc.dispose();
    _spin.dispose();
    super.dispose();
  }

  void _wait() {
    _delay?.cancel();
    _delay = Timer(widget.bufferingDelay, _show);
  }

  void _show() {
    if (!mounted) return;
    if (SereneMotion.reduced(context)) {
      _arc.value = 1;
    } else {
      _arc.forward();
      _spin.repeat();
    }
  }

  void _hide() {
    if (SereneMotion.reduced(context)) {
      _arc.value = 0;
    } else {
      _arc.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size ?? SereneFit.realDp(context, SereneSizes.playDisc);
    final box = math.max(size, SereneFit.minTapOf(context));
    return SerenePressable(
      shape: const CircleBorder(),
      pressedColor: SereneColors.transparent,
      width: box,
      height: box,
      alignment: Alignment.center,
      semanticLabel: widget.playing ? 'Pause' : 'Play',
      announceWhenDisabled: true,
      onTap: widget.onPressed,
      child: SizedBox.square(
        dimension: size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: AnimatedBuilder(
                animation: Listenable.merge([_arc, _spin]),
                builder: (context, _) => _arc.value == 0
                    ? const SizedBox.shrink()
                    : CustomPaint(key: const Key('sereneBufferingArc'), painter: _ArcPainter(_spin.value, _arc.value)),
              ),
            ),
            Container(
              width: size,
              height: size,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.strong),
              child: SerenePlayPauseIcon(playing: widget.playing, size: size * 0.46, color: SereneColors.onStrong),
            ),
          ],
        ),
      ),
    );
  }
}

/// A thin amber arc (about 100 degrees) a little outside the disc.
class _ArcPainter extends CustomPainter {
  _ArcPainter(this.turn, this.opacity);
  final double turn;
  final double opacity;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final stroke = math.max(2.0, s * 0.05);
    final radius = s / 2 + s * 0.04 + stroke / 2;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke
      ..color = SereneColors.on.withValues(alpha: opacity);
    canvas.drawArc(Rect.fromCircle(center: size.center(Offset.zero), radius: radius), -math.pi / 2 + turn * 2 * math.pi, 2 * math.pi * 0.28, false, paint);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.turn != turn || old.opacity != opacity;
}
