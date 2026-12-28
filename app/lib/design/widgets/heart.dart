// The like heart (design/MOTION.md section 5, research #82).
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../fit.dart';
import '../haptics.dart';
import '../icons.dart';
import '../../core/themes/theme_package.dart' show ThemeArt, ThemeCue;
import '../theme/effects.dart';
import '../theme/skin.dart';
import '../theme/theme_art.dart';
import '../tokens.dart';
import 'pressable.dart';

/// The heart that likes a song.
///
/// * **Like:** the outline fills (200 ms, enter curve, from 78% to 100% size) while one
///   small burst of 6 dots plays round it (450 ms in all, under the 500 ms limit).
///   [SereneHaptics.confirm] fires on the same frame the fill starts.
/// * **Unlike:** a quiet 150 ms fade back to the outline. No bounce, no burst, no
///   vibration.
/// * With "remove animations" on, the heart swaps instantly and there is no burst.
/// * The touch target is at least 48 real dp.
///
/// The widget is controlled: it shows [liked]. A tap calls [onChanged] with the new
/// value and starts the animation at once; the parent should rebuild with the new
/// [liked]. If [liked] changes by itself (a sync, another screen) the heart animates
/// to it without a vibration, because nothing was touched.
///
/// ```dart
/// SereneHeartButton(liked: song.liked, onChanged: (v) => setLiked(song, v))
/// ```
class SereneHeartButton extends StatefulWidget {
  const SereneHeartButton({super.key, required this.liked, required this.onChanged, this.size});

  final bool liked;
  final ValueChanged<bool>? onChanged;

  /// Icon size in layout units. Defaults to 28 real dp.
  final double? size;

  /// The fill (enter) and the whole burst. The burst is the longest part.
  static const Duration fillDuration = SereneMotion.short;
  static const Duration burstDuration = SereneMotion.long;

  /// The quiet fade back to the outline (the same 150 ms as the pressed look).
  static const Duration unlikeDuration = SerenePressable.releaseDuration;

  /// Dots in the burst.
  static const int dots = 6;

  @override
  State<SereneHeartButton> createState() => _SereneHeartButtonState();
}

class _SereneHeartButtonState extends State<SereneHeartButton> with TickerProviderStateMixin {
  late final AnimationController _fill = AnimationController(
    vsync: this,
    duration: SereneHeartButton.fillDuration,
    reverseDuration: SereneHeartButton.unlikeDuration,
    value: widget.liked ? 1 : 0,
  );
  late final AnimationController _burst = AnimationController(vsync: this, duration: SereneHeartButton.burstDuration);

  /// What the heart is going to (or is at); can run ahead of [SereneHeartButton.liked]
  /// for the frame between a tap and the parent's rebuild.
  late bool _target = widget.liked;

  @override
  void dispose() {
    _fill.dispose();
    _burst.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SereneHeartButton old) {
    super.didUpdateWidget(old);
    if (widget.liked != old.liked && widget.liked != _target) _go(widget.liked);
  }

  void _go(bool liked) {
    _target = liked;
    if (SereneMotion.reduced(context)) {
      _fill.value = liked ? 1 : 0;
      _burst.value = 0;
      setState(() {});
      return;
    }
    if (liked) {
      _fill.forward();
      _burst.forward(from: 0);
    } else {
      _burst.value = 0;
      _fill.reverse();
    }
    setState(() {});
  }

  void _tap() {
    final next = !_target;
    if (next) SereneHaptics.confirm();
    _go(next);
    ThemeEffects.instance.came(next ? ThemeCue.like : ThemeCue.unlike);
    widget.onChanged?.call(next);
  }

  @override
  Widget build(BuildContext context) {
    final size = widget.size ?? SereneFit.realDp(context, 28);
    final box = math.max(size, SereneFit.minTapOf(context));
    return SerenePressable(
      shape: const CircleBorder(),
      width: box,
      height: box,
      alignment: Alignment.center,
      semanticLabel: _target ? 'Unlike' : 'Like',
      announceWhenDisabled: true,
      onTap: widget.onChanged == null ? null : _tap,
      child: AnimatedBuilder(
        animation: Listenable.merge([_fill, _burst]),
        builder: (context, _) {
          final liking = _target;
          // Like: fill on the enter curve. Unlike: a plain linear fade, no scale.
          final f = liking ? SereneMotion.enter.transform(_fill.value) : _fill.value;
          final scale = liking ? 0.78 + 0.22 * f : 1.0;
          return SizedBox.square(
            dimension: size,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (_burst.value > 0 && _burst.value < 1 && Skin.now == null)
                  Positioned.fill(
                    child: CustomPaint(
                      key: const Key('sereneHeartBurst'),
                      painter: _BurstPainter(SereneMotion.enter.transform(_burst.value), _burst.value),
                    ),
                  ),
                Opacity(opacity: 1 - f, child: ThemeOr(ThemeArt.heartOff, size: size, own: SereneIcon(SereneIcons.heart, size: size, color: SereneColors.ink3))),
                Opacity(
                  key: const Key('sereneHeartFilled'),
                  opacity: f,
                  child: Transform.scale(scale: scale, child: ThemeOr(ThemeArt.heartOn, size: size, own: SereneIcon(SereneIcons.heartFilled, size: size, color: SereneColors.on))),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// The one painter of the burst: 6 dots fly out from the heart's edge, shrinking, and
/// fade over the last third. [t] is the eased flight, [raw] the linear time.
class _BurstPainter extends CustomPainter {
  _BurstPainter(this.t, this.raw);
  final double t;
  final double raw;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final centre = size.center(Offset.zero);
    final fade = raw < 0.6 ? 1.0 : (1 - (raw - 0.6) / 0.4).clamp(0.0, 1.0);
    final paint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < SereneHeartButton.dots; i++) {
      final angle = -math.pi / 2 + i * 2 * math.pi / SereneHeartButton.dots;
      final dist = s * (0.52 + 0.38 * t);
      final r = s * 0.075 * (1 - 0.7 * t);
      paint.color = (i.isEven ? SereneColors.on : SereneColors.amberLight).withValues(alpha: fade);
      canvas.drawCircle(centre + Offset(math.cos(angle), math.sin(angle)) * dist, r, paint);
    }
  }

  @override
  bool shouldRepaint(_BurstPainter old) => old.t != t || old.raw != raw;
}
