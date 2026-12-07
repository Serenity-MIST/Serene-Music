import 'dart:async' show Timer;
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'fit.dart';
import 'tokens.dart';

/// Launch animation (fix #11), the end card of the concept video (finale.html,
/// 9.1 s on): the teal wash condensed into a disc, the plum blossom blooming out of
/// it, then "Serene" landing letter by letter with "Music" under it.
///
/// The Android splash (res/values-v31/styles.xml, res/drawable/launch_background.xml)
/// shows the same 100 dp disc on the ground colour in the middle of the screen, so
/// the first Flutter frame looks exactly like the native splash and the bloom
/// carries on from it.
///
/// Put it over the app once: `SereneFit(child: SereneLaunchGate(child: child!))`.
/// The app builds and starts underneath; the overlay takes taps until it fades.
class SereneLaunchGate extends StatefulWidget {
  const SereneLaunchGate({super.key, required this.child, this.enabled});
  final Widget child;

  /// Null: on, except under `flutter test` (so app tests don't wait for it).
  final bool? enabled;

  /// Whole animation, including the fade out.
  static const total = Duration(milliseconds: 1900);

  /// Tests only: don't wait for the first frame to be rasterized before the bloom
  /// starts (the test binding may never report it).
  @visibleForTesting
  static bool skipFirstFrameWait = false;

  @override
  State<SereneLaunchGate> createState() => _SereneLaunchGateState();
}

class _SereneLaunchGateState extends State<SereneLaunchGate> with SingleTickerProviderStateMixin {
  /// Longest step the timeline takes in one tick, so a stalled frame pauses the
  /// bloom instead of skipping it.
  static const _maxStep = 1 / 30;

  /// If the first frame never reaches the screen, give up and show the app.
  static const _firstFrameTimeout = Duration(seconds: 15);

  final ValueNotifier<double> _time = ValueNotifier<double>(0);
  Ticker? _ticker;
  Timer? _timeout;
  Duration _last = Duration.zero;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    if (!(widget.enabled ?? !Platform.environment.containsKey('FLUTTER_TEST'))) {
      _done = true;
      return;
    }
    // Frame 0 (the bare disc, as the native splash) stays up until the first frame
    // is really on screen; only then does the clock start.
    _timeout = Timer(_firstFrameTimeout, _finish);
    _waitForFirstFrame().then((_) async {
      if (!mounted || _done) return;
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted || _done) return;
      _timeout?.cancel();
      _timeout = null;
      _ticker = createTicker(_onTick)..start();
    });
  }

  Future<void> _waitForFirstFrame() =>
      SereneLaunchGate.skipFirstFrameWait ? Future<void>.value() : WidgetsBinding.instance.waitUntilFirstFrameRasterized;

  void _onTick(Duration elapsed) {
    final step = math.min((elapsed - _last).inMicroseconds / 1e6, _maxStep);
    _last = elapsed;
    final t = _time.value + step;
    if (t >= SereneLaunchGate.total.inMicroseconds / 1e6) {
      _finish();
    } else {
      _time.value = t;
    }
  }

  void _finish() {
    _ticker?.stop();
    _timeout?.cancel();
    _timeout = null;
    if (mounted && !_done) setState(() => _done = true);
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _ticker?.dispose();
    _time.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Same tree shape in every state, so finishing (or being disabled) never makes
    // Flutter rebuild the app underneath; only the trailing overlay is removed.
    return Stack(textDirection: TextDirection.ltr, children: [
      Positioned.fill(child: widget.child),
      if (!_done)
        Positioned.fill(
          child: ValueListenableBuilder<double>(
            valueListenable: _time,
            builder: (context, t, _) => IgnorePointer(ignoring: t > _exitAt, child: SereneLaunch(time: t)),
          ),
        ),
    ]);
  }
}

const _exitAt = 1.55;

/// One frame of the launch animation at [time] seconds (0 = the native splash).
/// Stateless, so it can be shown at any moment (tests, the gallery).
class SereneLaunch extends StatelessWidget {
  const SereneLaunch({super.key, required this.time});
  final double time;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // Same real size on every phone as the native splash: the disc is 100 real dp
    // (300 mockup px on a 360 dp phone), so mockup px p is p / 3 real dp.
    final k = 1 / 3 / SereneFit.scaleOf(context);
    final c = Offset(mq.size.width / 2, mq.size.height / 2);
    final exit = SereneMotion.power3In.transform(_seg(time, _exitAt, 0.35));
    final word = SereneType.wordmark.copyWith(fontSize: 150 * k, fontWeight: FontWeight.w900, letterSpacing: 150 * k * -0.04, height: 1, color: SereneColors.ink);
    final music = TextStyle(fontFamily: SereneType.family, fontSize: 64 * k, fontWeight: FontWeight.w400, letterSpacing: 64 * k * 0.02, height: 1, color: SereneColors.ink2);
    const letters = 'Serene';
    // It sits above the app's Navigator, so it brings its own Material (no yellow
    // underline on the text).
    return Opacity(
      opacity: 1 - exit,
      child: Material(
        type: MaterialType.transparency,
        child: ColoredBox(
        color: SereneColors.ground,
        child: Stack(children: [
          Positioned.fill(child: CustomPaint(painter: SereneBloomPainter(time: time, centre: c, unit: 2 * k))),
          // "Serene": video top 1050 with the flower centre at 800, so 250 px below it.
          Positioned(
            left: 0,
            right: 0,
            top: c.dy + 250 * k,
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < letters.length; i++) _Letter(letters[i], word, _seg(time, 0.50 + 0.08 * i, 0.2)),
            ]),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: c.dy + 410 * k,
            child: Opacity(
              opacity: Curves.easeOutQuad.transform(_seg(time, 0.85, 0.3)),
              child: Text('Music', textAlign: TextAlign.center, style: music),
            ),
          ),
        ]),
        ),
      ),
    );
  }
}

class _Letter extends StatelessWidget {
  const _Letter(this.letter, this.style, this.p);
  final String letter;
  final TextStyle style;
  final double p;
  @override
  Widget build(BuildContext context) {
    final e = Curves.easeOutQuad.transform(p);
    final blur = 8 / 3 * (1 - e);
    Widget t = Text(letter, style: style);
    if (e <= 0) return Visibility.maintain(visible: false, child: t);
    if (blur > 0.05) t = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: t);
    return Opacity(opacity: e, child: t);
  }
}

/// 0..1 progress of a step that starts at [start] and lasts [length] seconds.
double _seg(double t, double start, double length) => ((t - start) / length).clamp(0.0, 1.0);

/// Paints the disc and the blossom at [time] (seconds) around [centre]; [unit] is the
/// size of one logo unit (the logo's viewBox is -100..100).
class SereneBloomPainter extends CustomPainter {
  SereneBloomPainter({required this.time, required this.centre, required this.unit});
  final double time;
  final Offset centre;
  final double unit;

  static final Path _outer = _petal(-10, -14, -26, -44, -50, -33, -77, -25, -93, -8, -93, -80);
  static final Path _inner = _petal(-10, -14, -17, -29, -38, -22, -56, -16, -67, -6, -67, -59);

  // M0,y0 C x1,y1 x2,y2 x3,y3 C x4,y4 x5,y5 0,y6 and its mirror, as in the SVG.
  static Path _petal(double y0, double y1, double x1, double x2, double y2, double x3, double y3, double x4, double y4, double x5, double y5, double y6) {
    return Path()
      ..moveTo(0, y0)
      ..cubicTo(x1, y1, x2, y2, x3, y3)
      ..cubicTo(x4, y4, x5, y5, 0, y6)
      ..cubicTo(-x5, y5, -x4, y4, -x3, y3)
      ..cubicTo(-x2, y2, -x1, y1, 0, y0)
      ..close();
  }

  static const _rad = math.pi / 180;

  @override
  void paint(Canvas canvas, Size size) {
    // The disc: the Calm wash condensed (radius 150 px = 75 logo units), fading as
    // the flower opens.
    final discOpacity = 1 - Curves.easeInQuad.transform(_seg(time, 0.45, 0.4));
    if (discOpacity > 0) {
      canvas.drawCircle(centre, 75 * unit, Paint()..color = SereneColors.calmBase.withValues(alpha: discOpacity));
    }
    canvas.save();
    canvas.translate(centre.dx, centre.dy);
    canvas.scale(unit);
    canvas.rotate(-10 * _rad);

    final petalFill = Paint()..color = const Color(0xFFC8262A);
    final petalLine = Paint()
      ..color = const Color(0xFF8C1218)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeJoin = StrokeJoin.round;
    for (var i = 0; i < 5; i++) {
      final p = SereneMotion.expoOut.transform(_seg(time, 0.10 + 0.06 * i, 0.7));
      if (p <= 0) continue;
      canvas.save();
      canvas.rotate((72 * i + -50 * (1 - p)) * _rad);
      canvas.scale(p);
      canvas.drawPath(_outer, petalFill);
      canvas.drawPath(_outer, petalLine);
      canvas.restore();
    }

    final inner = SereneMotion.expoOut.transform(_seg(time, 0.25, 0.6));
    if (inner > 0) {
      canvas.save();
      canvas.scale(inner);
      final core = Paint()
        ..shader = ui.Gradient.radial(Offset.zero, 70, const [Color(0xFFF26A4F), Color(0xFFE24A3B), Color(0xFFD23A30)], const [0, 0.6, 1]);
      final coreLine = Paint()
        ..color = const Color(0xFFA3171D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..strokeJoin = StrokeJoin.round;
      for (var i = 0; i < 5; i++) {
        canvas.save();
        canvas.rotate(72 * i * _rad);
        canvas.drawPath(_inner, core);
        canvas.drawPath(_inner, coreLine);
        canvas.restore();
      }
      canvas.drawCircle(Offset.zero, 16, core);
      canvas.restore();
    }

    const cream = Color(0xFFF3D9A4);
    for (var i = 0; i < 5; i++) {
      final o = _seg(time, 0.45 + 0.05 * i, 0.3);
      if (o <= 0) continue;
      final c = cream.withValues(alpha: o);
      canvas.save();
      canvas.rotate(72 * i * _rad);
      canvas.drawPath(
          Path()
            ..moveTo(0, 0)
            ..quadraticBezierTo(5, -22, 2, -46),
          Paint()
            ..color = c
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3.2
            ..strokeCap = StrokeCap.round);
      canvas.drawCircle(const Offset(2, -46), 4.5, Paint()..color = c);
      canvas.restore();
    }
    final mid = _seg(time, 0.45, 0.3);
    if (mid > 0) canvas.drawCircle(Offset.zero, 4, Paint()..color = cream.withValues(alpha: mid));
    canvas.restore();
  }

  @override
  bool shouldRepaint(SereneBloomPainter old) => old.time != time || old.centre != centre || old.unit != unit;
}
