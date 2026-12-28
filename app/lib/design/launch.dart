import 'dart:async' show Timer;
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import 'fit.dart';
import 'theme/opening.dart';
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
  static const total = Duration(milliseconds: 950);

  /// Tests only: don't wait for the first frame to be rasterized before the bloom
  /// starts (the test binding may never report it).
  @visibleForTesting
  static bool skipFirstFrameWait = false;

  /// Set once a [SereneBoot] has been shown: it already played the bloom, so a gate
  /// created after it shows its child straight away (no second bloom).
  static bool played = false;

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
    if (SereneLaunchGate.played || !(widget.enabled ?? !Platform.environment.containsKey('FLUTTER_TEST'))) {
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

/// The motion is the original 1.15 s bloom sped up to 0.6x (fix #181): fully formed
/// at [_exitAt] (the COLD end: disc, petals, inner flower, "Serene", "Music").
const _timeScale = 0.6;
const _exitAt = 0.69;
const _exitLen = 0.25;

/// The WARM end: where the flower alone (disc, petals, inner flower) is fully formed,
/// from the painter's own steps: the last petal (i = 4) ends at bt 0.10 + 0.06 * 4 + 0.7
/// = 1.04 (the inner part ends at 0.85, the middle dots at 0.95, the disc at 0.85).
/// At the same 0.6x pace that is 0.624 s.
const _warmEnd = (0.10 + 0.06 * 4 + 0.7) * _timeScale;

/// Starts the app's boot work at once and shows the launch bloom meanwhile. Use it
/// directly as `runApp(SereneBoot(boot: ...))`: it brings its own MediaQuery,
/// Directionality and [SereneFit] for the overlay, so the first frame is the bare
/// disc exactly as the native splash.
///
/// Order of events (the bloom is Serene's signature: it is never cut short, never
/// skipped, and never jumped on a tap):
///  1. The sequence plays to its end: COLD (the first [SereneBoot] of the process) is
///     the whole bloom with "Serene" and "Music" ([coldEnd]); WARM is the flower
///     blooming alone, no text ([warmEnd]).
///  2. At the end the picture is still. Only now is the app mounted underneath (so its
///     one heavy first build lands on a still frame). If [boot] has not returned yet,
///     the last frame holds with a very gentle breath (2% scale, 2.4 s) until it has.
///  3. Once the app has drawn its first frame, the overlay fades out over
///     [exitDuration] while the app rises 10 dp. Then the overlay is removed.
/// If [boot] throws, [errorBuilder] (or a plain message) is shown instead. The app's
/// own [SereneLaunchGate] does not bloom again.
///
/// What counts as warm:
///  * a second [SereneBoot] in the same Dart isolate;
///  * the app coming back to the foreground after its Android activity was destroyed
///    while the process lived. The activity is an AudioServiceActivity with a cached
///    engine, so [SereneBoot] is NOT mounted again then: the engine reports
///    [AppLifecycleState.detached] and later [AppLifecycleState.resumed], and an
///    [AppLifecycleListener] here shows the short overlay over the already built app.
///    In tests drive it with `binding.handleAppLifecycleStateChanged(detached)` then
///    `(resumed)`. Limit: it relies on the engine reporting `detached` when the activity
///    goes; if a device or Android version does not, nothing blooms.
/// A plain pause and resume (switching apps, screen off) never blooms.
class SereneBoot extends StatefulWidget {
  const SereneBoot({super.key, required this.boot, this.errorBuilder});
  final Future<Widget> Function() boot;
  final Widget Function(Object error, StackTrace stack)? errorBuilder;

  /// Key of the bloom overlay, present only while it is on screen.
  static const overlayKey = ValueKey<String>('serene-boot-overlay');

  /// Where the cold sequence ends (the bloom time line, in seconds at 0.6x).
  static const coldEnd = _exitAt;

  /// Where the warm (flower only) sequence ends.
  static const warmEnd = _warmEnd;

  /// The overlay's fade out, with the app rising under it.
  static const exitDuration = Duration(milliseconds: 250);

  /// False while a bloom overlay is up (cold, or the short warm one), true once it is
  /// removed. True when no [SereneBoot] ever ran (tests). First-time hints wait on it.
  static final ValueNotifier<bool> finished = ValueNotifier<bool>(true);

  /// Set when the first [SereneBoot] of this Dart isolate starts. Any later one (main()
  /// run again, or a re-mount while the process is alive) plays the short, warm
  /// version. In-process only.
  static bool _bootedOnce = false;

  /// Tests only: forget that a [SereneBoot] has already run, so the next one is cold.
  @visibleForTesting
  static void resetWarmStart() => _bootedOnce = false;

  @override
  State<SereneBoot> createState() => _SereneBootState();
}

/// Bloom clock: [time] is the bloom timeline, [breath] the hold-breathing seconds.
class _BootClock extends ChangeNotifier {
  double time = 0;
  double breath = 0;
  void changed() => notifyListeners();
}

// Two controllers, never running together: the ticker plays the sequence and the
// breath; at the end of the hold it is disposed and the fade controller takes over.
class _SereneBootState extends State<SereneBoot> with TickerProviderStateMixin {
  static const _maxStep = 1 / 30;
  static const _firstFrameTimeout = Duration(seconds: 15);
  static const _breathPeriod = 2.4;
  static const _breathAmount = 0.02;
  static const _riseDp = 10.0;

  final _clock = _BootClock();
  late final AnimationController _fade = AnimationController(vsync: this, duration: SereneBoot.exitDuration);
  // Overlay: 1 -> 0 on the same power curve the bloom always used; Home: eases up.
  late final Animation<double> _overlayOpacity = Tween<double>(begin: 1, end: 0).chain(CurveTween(curve: SereneMotion.power3In)).animate(_fade);
  late final Animation<double> _rise = CurveTween(curve: Curves.easeOutCubic).animate(_fade);

  AppLifecycleListener? _lifecycle;
  bool _wasDetached = false;
  bool _warm = false; // this run is the short one: the flower only
  Ticker? _ticker;
  Timer? _timeout;
  Duration _last = Duration.zero;
  Widget? _app; // what boot returned
  bool _appMounted = false; // _app is in the tree (only from the sequence end on)
  bool _appDrawn = false; // it has had its first frame
  bool _atEnd = false; // the sequence has reached its end
  bool _exiting = false;
  bool _done = false; // overlay removed

  /// A theme's own opening, in place of the bloom.
  ThemeOpening? _themed;

  double get _end => _themed?.length ?? (_warm ? _warmEnd : _exitAt);

  @override
  void initState() {
    super.initState();
    SereneLaunchGate.played = true;
    _warm = SereneBoot._bootedOnce;
    SereneBoot._bootedOnce = true;
    SereneBoot.finished.value = false;
    _themed = ThemeOpening.now;
    if (_warm) _clock.time = _themed?.length ?? 0;
    _warmFonts();
    _lifecycle = AppLifecycleListener(onStateChange: _onLifecycle);
    _timeout = Timer(_firstFrameTimeout, _startClock);
    (SereneLaunchGate.skipFirstFrameWait ? Future<void>.value() : WidgetsBinding.instance.waitUntilFirstFrameRasterized).then((_) async {
      if (!mounted) return;
      await SchedulerBinding.instance.endOfFrame;
      _startClock();
    });
    _runBoot();
  }

  /// Lays the wordmark and "Music" out once, so the font is loaded before the letters land.
  void _warmFonts() {
    try {
      for (final (text, style) in [
        ('Serene', SereneType.wordmark.copyWith(fontSize: 50, fontWeight: FontWeight.w900)),
        ('Music', const TextStyle(fontFamily: SereneType.family, fontSize: 21)),
      ]) {
        (TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr)..layout()).dispose();
      }
    } catch (_) {/* a missing font only costs the warm-up */}
  }

  /// Android activity destroyed while the process lives (`detached`), then back
  /// (`resumed`): the short bloom over the app that is already built. Pause and resume
  /// alone never reach `detached`, so they do nothing.
  void _onLifecycle(AppLifecycleState state) {
    if (state == AppLifecycleState.detached) {
      _wasDetached = true;
    } else if (state == AppLifecycleState.resumed && _wasDetached) {
      _wasDetached = false;
      // Only over a finished start-up: the first bloom is still playing otherwise.
      if (mounted && _done && _appMounted) _replayWarm();
    }
  }

  void _replayWarm() {
    setState(() {
      _warm = true;
      _done = false;
      _exiting = false;
      _atEnd = false;
      _themed = ThemeOpening.now;
      _clock.time = _themed?.length ?? 0; // a theme's: only the way back into the app
      _clock.breath = 0;
      _fade.value = 0; // the app waits 10 dp low, under the opaque overlay
    });
    SereneBoot.finished.value = false;
    _last = Duration.zero;
    _startClock();
  }

  Future<void> _runBoot() async {
    Widget app;
    try {
      app = await widget.boot();
    } catch (e, s) {
      app = widget.errorBuilder?.call(e, s) ?? const _BootError();
    }
    if (!mounted) return;
    _app = app;
    _mountApp();
  }

  void _startClock() {
    _timeout?.cancel();
    _timeout = null;
    if (!mounted || _ticker != null || _done) return;
    _ticker = createTicker(_onTick)..start();
  }

  void _onTick(Duration elapsed) {
    final step = math.min((elapsed - _last).inMicroseconds / 1e6, _maxStep);
    _last = elapsed;
    final themed = _themed;
    if (_exiting && themed != null) {
      final before = _clock.time;
      _clock.time += step;
      themed.fire(before, _clock.time, MediaQueryData.fromView(View.of(context)).size);
      ThemeOpening.leaving.value = _clock.time - themed.length;
      if (_clock.time >= themed.length + themed.handoff) return _leave();
    } else if (!_atEnd) {
      final before = _clock.time;
      // Nothing moves with "remove animations" on: its last picture, then Home.
      _clock.time = themed != null && _calm ? _end : math.min(_clock.time + step, _end);
      if (!_calm) themed?.fire(before, _clock.time, MediaQueryData.fromView(View.of(context)).size);
      if (_clock.time >= _end) {
        _atEnd = true;
        _mountApp();
      }
    } else {
      _clock.breath += step; // holding the finished picture until the app is in
    }
    _clock.changed();
  }

  /// Puts the app under the overlay, but only on the still last frame, then waits for
  /// its first frame before the exit.
  Future<void> _mountApp() async {
    if (!_atEnd || _app == null) return;
    if (!_appMounted) {
      setState(() => _appMounted = true);
      await SchedulerBinding.instance.endOfFrame;
      if (!mounted) return;
      _appDrawn = true;
    }
    _maybeExit();
  }

  bool get _calm => View.of(context).platformDispatcher.accessibilityFeatures.disableAnimations;

  /// The theme's opening has given way to Home.
  void _leave() {
    _ticker?.dispose();
    _ticker = null;
    ThemeOpening.leaving.value = null;
    if (mounted) setState(() => _done = true);
    SereneBoot.finished.value = true;
  }

  Future<void> _maybeExit() async {
    if (_exiting || !_atEnd || !_appDrawn || !mounted) return;
    final themed = _themed;
    if (themed != null && themed.handoff > 0 && !_calm) {
      _fade.value = 1; // the parts of Home move by themselves
      ThemeOpening.leaving.value = 0;
      setState(() => _exiting = true);
      return;
    }
    if (themed != null && _calm && !_warm) {
      _exiting = true;
      await Future<void>.delayed(Duration(milliseconds: (themed.still * 1000).round()));
      if (!mounted) return;
    }
    _ticker?.dispose(); // the one ticker is done; the fade takes over
    _ticker = null;
    setState(() => _exiting = true);
    _fade.forward().whenComplete(() {
      if (mounted) setState(() => _done = true);
      SereneBoot.finished.value = true;
    });
  }

  @override
  void dispose() {
    SereneBoot.finished.value = true;
    ThemeOpening.leaving.value = null;
    _timeout?.cancel();
    _lifecycle?.dispose();
    _ticker?.dispose();
    _fade.dispose();
    _clock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Same tree shape in every state: the app is only swapped into its slot and the
    // trailing overlay removed, so nothing is rebuilt. The app is never inside an
    // Opacity or a saveLayer: it only moves (a transform); the OVERLAY fades.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: SereneColors.ground,
        child: Stack(children: [
          Positioned.fill(
            child: AnimatedBuilder(
              animation: _rise,
              child: _appMounted ? _app : const SizedBox.shrink(),
              builder: (context, app) => Transform.translate(offset: Offset(0, _riseDp * (1 - _rise.value)), child: app),
            ),
          ),
          if (!_done)
            Positioned.fill(
              key: SereneBoot.overlayKey,
              child: MediaQuery.fromView(
                view: View.of(context),
                child: _fitted(
                  _themed != null,
                  ListenableBuilder(
                    listenable: _clock,
                    builder: (context, _) => IgnorePointer(
                      ignoring: _exiting,
                      child: _themed != null ? FadeTransition(opacity: _themed!.handoff > 0 && !_calm ? kAlwaysCompleteAnimation : _overlayOpacity, child: CustomPaint(size: Size.infinite, painter: ThemeOpeningPainter(_themed!, _clock.time))) : SereneLaunch(
                        time: _clock.time,
                        fade: _overlayOpacity,
                        words: !_warm,
                        flowerScale: 1 + _breathAmount * math.sin(2 * math.pi * _clock.breath / _breathPeriod),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _BootError extends StatelessWidget {
  const _BootError();
  @override
  Widget build(BuildContext context) => ColoredBox(
        color: SereneColors.ground,
        child: Center(
          child: Text(
            'Serene could not start.',
            textAlign: TextAlign.center,
            style: TextStyle(fontFamily: SereneType.family, fontSize: 18, color: SereneColors.ink, decoration: TextDecoration.none),
          ),
        ),
      );
}

/// One frame of the launch animation at [time] seconds (0 = the native splash).
/// Stateless, so it can be shown at any moment (tests, the gallery). [flowerScale]
/// breathes the flower (and disc) a little while [SereneBoot] waits. [words] false
/// leaves out "Serene" and "Music" (the short, warm bloom). [fade] is the overlay's
/// opacity; null: taken from [time] (the gate's own exit).
///
/// Cached pieces: the bloom and every letter sit in their own RepaintBoundary, and a
/// letter or "Music" that is already fully in compares equal, so it is neither rebuilt
/// nor repainted again.
class SereneLaunch extends StatelessWidget {
  const SereneLaunch({super.key, required this.time, this.flowerScale = 1, this.fade, this.words = true});
  final double time;
  final Animation<double>? fade;
  final double flowerScale;
  final bool words;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    // Same real size on every phone as the native splash: the disc is 100 real dp
    // (300 mockup px on a 360 dp phone), so mockup px p is p / 3 real dp.
    final k = 1 / 3 / SereneFit.scaleOf(context);
    final c = Offset(mq.size.width / 2, mq.size.height / 2);
    final bt = time / _timeScale; // the bloom timeline, in its original seconds
    final opacity = fade ?? AlwaysStoppedAnimation<double>(1 - SereneMotion.power3In.transform(_seg(time, _exitAt, _exitLen)));
    final word = SereneType.wordmark.copyWith(fontSize: 150 * k, fontWeight: FontWeight.w900, letterSpacing: 150 * k * -0.04, height: 1, color: SereneColors.ink);
    final music = TextStyle(fontFamily: SereneType.family, fontSize: 64 * k, fontWeight: FontWeight.w400, letterSpacing: 64 * k * 0.02, height: 1, color: SereneColors.ink2);
    const letters = 'Serene';
    // It sits above the app's Navigator, so it brings its own Material (no yellow
    // underline on the text).
    return FadeTransition(
      opacity: opacity,
      child: Material(
        type: MaterialType.transparency,
        child: ColoredBox(
          color: SereneColors.ground,
          child: Stack(children: [
            Positioned.fill(
              child: RepaintBoundary(child: CustomPaint(painter: SereneBloomPainter(time: bt, centre: c, unit: 2 * k * flowerScale))),
            ),
            if (words) ...[
              // "Serene": video top 1050 with the flower centre at 800, so 250 px below it.
              Positioned(
                left: 0,
                right: 0,
                top: c.dy + 250 * k,
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  for (var i = 0; i < letters.length; i++) _Letter(letters[i], word, _seg(bt, 0.50 + 0.08 * i, 0.2)),
                ]),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: c.dy + 410 * k,
                child: _Music(music, _seg(bt, 0.85, 0.3)),
              ),
            ],
          ]),
        ),
      ),
    );
  }
}

/// A finished letter or "Music" keeps the very same built widget, so Flutter does not
/// rebuild it and its RepaintBoundary does not repaint it again.
abstract class _Still extends StatefulWidget {
  const _Still(this.p);
  final double p;
  Widget buildAt(double e);
  @override
  State<_Still> createState() => _StillState();
}

class _StillState extends State<_Still> {
  Widget? _final;

  @override
  Widget build(BuildContext context) {
    if (_final != null) return _final!;
    final e = Curves.easeOutQuad.transform(widget.p);
    final w = widget.buildAt(e);
    if (e >= 1) _final = w;
    return w;
  }
}

class _Letter extends _Still {
  const _Letter(this.letter, this.style, super.p);
  final String letter;
  final TextStyle style;

  @override
  Widget buildAt(double e) {
    final blur = 8 / 3 * (1 - e);
    Widget t = Text(letter, style: style);
    if (e <= 0) return Visibility.maintain(visible: false, child: t);
    if (blur > 0.05) t = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur), child: t);
    if (e < 1) t = Opacity(opacity: e, child: t);
    return RepaintBoundary(child: t);
  }
}

class _Music extends _Still {
  const _Music(this.style, super.p);
  final TextStyle style;

  @override
  Widget buildAt(double e) {
    Widget t = Text('Music', textAlign: TextAlign.center, style: style);
    if (e < 1) t = Opacity(opacity: e, child: t);
    return RepaintBoundary(child: t);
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

/// A theme's opening fits itself to the whole window. In the phone's shape it was a strip
/// in the middle of a PC's screen.
Widget _fitted(bool themed, Widget child) => themed ? child : SereneFit(child: child);
