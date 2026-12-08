// Fix round 2, #12: the calm ambience behind Now Playing and Calm. The player gives no
// audio level, so it breathes with the track's bpm (kept in phase with the playback
// position when one is given), or follows a real `level` if one ever exists.
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../cover_colors.dart';
import '../tokens.dart';

/// Which screen the ambience sits behind.
enum SereneAmbienceStyle {
  /// A soft glow behind the cover, upper middle, with a few drifting blobs.
  nowPlaying,

  /// Slower, softer and much quieter; the blobs fill the screen.
  calm,
}

/// A calm background that reacts to the music. Put it at the back of a Stack (or pass
/// the screen as [child]). It fills the space it is given.
///
/// Motion: the glow scales by +-3% and its opacity moves +-10% on every beat (a quick
/// eased attack and a slow release), and big soft blobs drift over 20 to 40 second
/// loops. Paused, the motion eases to still over about 1.2 s; a new cover crossfades
/// over about 800 ms. With the system's "remove animations" switch on it stays still.
/// It repaints from one ticker with no widget rebuilds, no saveLayer and no blur filter.
///
/// Cost: each gradient is baked once into a small cached image (rebuilt only when the
/// colours or style change, plus once per frame during a cover crossfade). The motion is
/// all transform and opacity of those images, so it keeps full frame rate. The ticker is
/// stopped when paused, in reduced motion, or when the app is not resumed; a TickerMode
/// that is off mutes it.
class SereneAmbience extends StatefulWidget {
  const SereneAmbience({
    super.key,
    required this.colors,
    this.playing = true,
    this.bpm,
    this.position,
    this.level,
    this.style = SereneAmbienceStyle.nowPlaying,
    this.child,
  });

  /// From `sereneCoverColors(...)`; use `SereneCoverColors.fallback` when there is none.
  final SereneCoverColors colors;

  /// False eases everything to still.
  final bool playing;

  /// Beats per minute of the track. Null (or 0) uses a calm 72.
  final int? bpm;

  /// The playback position. When given, the beat stays in phase with it.
  final ValueListenable<Duration>? position;

  /// A real audio level, 0 to 1, if one ever exists. When given it replaces the
  /// synthetic beat (smoothed: fast up, slow down).
  final ValueListenable<double>? level;

  final SereneAmbienceStyle style;

  /// Drawn on top of the ambience.
  final Widget? child;

  static const defaultBpm = 72;

  @override
  State<SereneAmbience> createState() => SereneAmbienceState();
}

class SereneAmbienceState extends State<SereneAmbience> with SingleTickerProviderStateMixin, WidgetsBindingObserver implements Listenable {
  /// Side (px) of each cached gradient image. The gradients are smooth, so this is plenty.
  static const bakeSide = 192.0;

  static const _settle = 1.2; // seconds to ease to still / back up
  static const _fade = 0.8; // seconds to crossfade a new cover

  late final Ticker _ticker = createTicker(_onTick);
  final _repaint = _Notifier();
  Duration? _last;

  double _motion = 0; // 0 still .. 1 moving (linear ramp; eased when used)
  double _drift = 0; // seconds of drift, advances with motion
  double _phase = 0; // beat phase 0..1
  double _pulse = 0; // 0..1 shaped beat, or the smoothed level
  bool _reduced = false;
  bool _wasMuted = false;
  bool _resumed = true; // app lifecycle: no ticker while not resumed

  // The cached gradient images, rebuilt only when the colours or the style change.
  _Baked? _cache;

  /// How many times the gradients were baked. For tests.
  @visibleForTesting
  int bakeCount = 0;

  _Baked _baked(SereneAmbienceStyle style) {
    final colors = _shown;
    final c = _cache;
    if (c != null && c.style == style && c.colors == colors) return c;
    c?.dispose();
    bakeCount++;
    final bc = _AmbiencePainter.blobColors(style, colors);
    final ba = _AmbiencePainter.blobAlpha(style);
    return _cache = _Baked(
      style,
      colors,
      [for (var i = 0; i < 3; i++) _AmbiencePainter.bakeBlob(bc[i], ba[i])],
      _AmbiencePainter.bakeGlow(colors, _AmbiencePainter.glowBase(style)),
    );
  }

  Duration? _lastPos; // last position seen, and how long ago (seconds) it changed
  double _sincePos = 0;

  late SereneCoverColors _from = widget.colors;
  late SereneCoverColors _to = widget.colors;
  double _fadeT = 1;

  /// 0 (still) to 1 (full motion), eased. For tests.
  @visibleForTesting
  double get motion => _ease(_motion);

  /// The current pulse, 0 to 1. For tests.
  @visibleForTesting
  double get pulse => _pulse;

  /// Beat phase, 0 to 1. For tests.
  @visibleForTesting
  double get phase => _phase;

  /// True while the ticker is running. For tests.
  @visibleForTesting
  bool get ticking => _ticker.isActive;

  int get _bpm => (widget.bpm == null || widget.bpm! <= 0) ? SereneAmbience.defaultBpm : widget.bpm!;
  bool get _wantMotion => widget.playing && !_reduced;

  static double _ease(double t) => t * t * (3 - 2 * t);

  /// Eased attack (first 15% of the beat), slow release for the rest.
  static double beatShape(double phase) {
    const attack = 0.15;
    final p = phase - phase.floorToDouble();
    if (p < attack) {
      final u = p / attack;
      return 1 - math.pow(1 - u, 3).toDouble();
    }
    final u = (p - attack) / (1 - attack);
    return 1 - _ease(u);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _resumed = (WidgetsBinding.instance.lifecycleState ?? AppLifecycleState.resumed) == AppLifecycleState.resumed;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed == _resumed) return;
    _resumed = resumed;
    if (resumed) {
      _kick();
    } else {
      _stop(); // nothing is visible: no ticker, no frames
    }
  }

  SereneCoverColors get _shown => _fadeT >= 1 ? _to : _lerpColors(_from, _to, _ease(_fadeT));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // A ticker muted by TickerMode resumes with a long gap: restart the clock.
    if (_ticker.muted != _wasMuted) {
      _wasMuted = _ticker.muted;
      _last = null;
    }
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (reduced != _reduced) {
      _reduced = reduced;
      if (reduced) {
        _motion = 0;
        _pulse = 0;
        _fadeT = 1;
        _from = _to;
        _stop();
        _repaint.poke();
      }
    }
    _kick();
  }

  @override
  void didUpdateWidget(SereneAmbience oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.colors != widget.colors) {
      if (_reduced) {
        _from = _to = widget.colors;
        _fadeT = 1;
        _repaint.poke();
      } else {
        _from = _shown;
        _to = widget.colors;
        _fadeT = 0;
      }
    }
    _kick();
  }

  void _kick() {
    if (_reduced || !_resumed) return;
    if (_wantMotion || _motion > 0 || _fadeT < 1) {
      if (!_ticker.isActive) {
        _last = null;
        _ticker.start();
      }
    }
  }

  void _stop() {
    if (_ticker.isActive) _ticker.stop();
  }

  void _onTick(Duration elapsed) {
    final prev = _last;
    final dt = prev == null ? 0.0 : (elapsed - prev).inMicroseconds / 1e6;
    _last = elapsed;
    step(dt);
    if (!_wantMotion && _motion <= 0 && _fadeT >= 1) {
      _stop();
      _pulse = 0;
      _repaint.poke();
    }
  }

  /// Advances the animation by [dt] seconds. The ticker calls this; tests may too.
  @visibleForTesting
  void step(double dt) {
    _advance(dt);
    _repaint.poke();
  }

  void _advance(double dt) {
    // Ease to still and back.
    final target = _wantMotion ? 1.0 : 0.0;
    final d = dt / _settle;
    _motion = target > _motion ? math.min(target, _motion + d) : math.max(target, _motion - d);
    if (_fadeT < 1) _fadeT = math.min(1, _fadeT + dt / _fade);
    _drift += dt * _ease(_motion);

    final level = widget.level;
    if (level != null) {
      final l = level.value.clamp(0.0, 1.0);
      final tau = l > _pulse ? 0.08 : 0.35;
      _pulse += (l - _pulse) * (1 - math.exp(-dt / tau));
      return;
    }

    final beatsPerSecond = _bpm / 60.0;
    final pos = widget.position?.value;
    if (pos != null && widget.playing) {
      if (pos != _lastPos) {
        _lastPos = pos;
        _sincePos = 0;
      } else {
        _sincePos += dt;
      }
      _phase = ((pos.inMicroseconds / 1e6 + _sincePos) * beatsPerSecond) % 1.0;
    } else {
      _phase = (_phase + dt * beatsPerSecond * _ease(_motion)) % 1.0;
    }
    _pulse = beatShape(_phase);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _cache?.dispose();
    _cache = null;
    _repaint.dispose();
    super.dispose();
  }

  // Listenable for the painter: any change to the clock repaints it.
  @override
  void addListener(VoidCallback l) => _repaint.addListener(l);
  @override
  void removeListener(VoidCallback l) => _repaint.removeListener(l);

  @override
  Widget build(BuildContext context) {
    // Pure decoration: nothing here is for a screen reader.
    final paint = ExcludeSemantics(
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _AmbiencePainter(this, widget.style),
          child: const SizedBox.expand(),
        ),
      ),
    );
    if (widget.child == null) return paint;
    return Stack(fit: StackFit.expand, children: [paint, widget.child!]);
  }
}

class _Notifier extends ChangeNotifier {
  void poke() => notifyListeners();
}

SereneCoverColors _lerpColors(SereneCoverColors a, SereneCoverColors b, double t) => SereneCoverColors(
      tint: Color.lerp(a.tint, b.tint, t)!,
      accent: Color.lerp(a.accent, b.accent, t)!,
      accent2: Color.lerp(a.accent2, b.accent2, t)!,
    );

class _AmbiencePainter extends CustomPainter {
  _AmbiencePainter(this.s, this.style) : super(repaint: s);
  final SereneAmbienceState s;
  final SereneAmbienceStyle style;

  // Per blob: centre (x, y) as a fraction of the size, drift radius, loop seconds, phase.
  static const _blobsNp = [
    (0.30, 0.34, 0.14, 0.12, 31.0, 0.0),
    (0.74, 0.50, 0.12, 0.10, 23.0, 2.1),
    (0.50, 0.74, 0.16, 0.08, 37.0, 4.2),
  ];
  static const _blobsCalm = [
    (0.28, 0.28, 0.16, 0.12, 40.0, 1.0),
    (0.76, 0.48, 0.14, 0.12, 33.0, 3.0),
    (0.40, 0.80, 0.18, 0.10, 38.0, 5.0),
  ];

  static List<Color> blobColors(SereneAmbienceStyle style, SereneCoverColors colors) => style == SereneAmbienceStyle.calm
      ? [
          Color.lerp(SereneColors.calmBlob1, colors.accent, 0.35)!,
          Color.lerp(SereneColors.calmBlob2, colors.tint, 0.5)!,
          Color.lerp(SereneColors.calmBlob3, colors.tint, 0.4)!,
        ]
      : [colors.accent2, colors.tint, colors.accent];

  static List<double> blobAlpha(SereneAmbienceStyle style) =>
      style == SereneAmbienceStyle.calm ? const [0.30, 0.34, 0.26] : const [0.12, 0.20, 0.10];

  static double glowBase(SereneAmbienceStyle style) => style == SereneAmbienceStyle.calm ? 0.22 : 0.46;

  static Color _a(Color c, double alpha) => c.withValues(alpha: alpha.clamp(0.0, 1.0));

  /// Bakes one radial blob into a small square image (the gradient is smooth, so it is
  /// drawn scaled up).
  static ui.Image bakeBlob(Color color, double alpha) =>
      _bake([_a(color, alpha), _a(color, alpha * 0.45), _a(color, 0)], const [0, 0.5, 1]);

  static ui.Image bakeGlow(SereneCoverColors c, double alpha) =>
      _bake([_a(c.accent, alpha), _a(Color.lerp(c.accent2, c.tint, 0.5)!, alpha * 0.45), _a(c.tint, 0)], const [0, 0.42, 1]);

  static ui.Image _bake(List<Color> colors, List<double> stops) {
    const side = SereneAmbienceState.bakeSide;
    const rect = Rect.fromLTWH(0, 0, side, side);
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRect(rect, Paint()..shader = RadialGradient(colors: colors, stops: stops).createShader(rect));
    final pic = rec.endRecording();
    final img = pic.toImageSync(side.toInt(), side.toInt());
    pic.dispose();
    return img;
  }

  static final _opaque = Paint()..filterQuality = FilterQuality.low;

  /// Draws a baked [img] centred on [c] so its gradient has radius [r].
  static void _stamp(Canvas canvas, ui.Image img, Offset c, double r, double opacity) {
    const side = SereneAmbienceState.bakeSide;
    final paint = opacity == 1
        ? _opaque
        : (Paint()
          ..filterQuality = FilterQuality.low
          ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0)));
    canvas.drawImageRect(img, const Rect.fromLTWH(0, 0, side, side), Rect.fromCircle(center: c, radius: r), paint);
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.clipRect(Offset.zero & size); // a plain clip, not a saveLayer
    final baked = s._baked(style);
    final w = size.width, h = size.height;
    final calm = style == SereneAmbienceStyle.calm;
    final m = s.motion;
    // The beat's reach: full on Now Playing, a third of it in Calm.
    final beat = (s._pulse * 2 - 1) * m * (calm ? 0.35 : 1.0);
    final drift = s._drift * (calm ? 0.6 : 1.0);

    // Drifting blobs: the cached blobs, moved.
    final blobs = calm ? _blobsCalm : _blobsNp;
    final blobRadius = calm ? 0.75 : 0.62;
    for (var i = 0; i < 3; i++) {
      final b = blobs[i];
      final a = 2 * math.pi * drift / b.$5 + b.$6;
      final c = Offset(w * (b.$1 + b.$3 * math.sin(a)), h * (b.$2 + b.$4 * math.cos(a * 0.8)));
      _stamp(canvas, baked.blobs[i], c, math.max(w, h * 0.5) * blobRadius, 1);
    }

    // The glow behind the cover (upper middle on Now Playing, centre in Calm): the cached
    // glow, scaled by the beat, its opacity following the beat.
    final centre = Offset(w * 0.5, h * (calm ? 0.42 : 0.30));
    final r = w * (calm ? 0.8 : 0.72) * (1 + 0.03 * beat);
    _stamp(canvas, baked.glow, centre, r, 1 + 0.10 * beat);
  }

  @override
  bool shouldRepaint(_AmbiencePainter old) => old.s != s || old.style != style;
}

class _Baked {
  _Baked(this.style, this.colors, this.blobs, this.glow);
  final SereneAmbienceStyle style;
  final SereneCoverColors colors;
  final List<ui.Image> blobs;
  final ui.Image glow;

  void dispose() {
    for (final b in blobs) {
      b.dispose();
    }
    glow.dispose();
  }
}
