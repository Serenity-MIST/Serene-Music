/// Calm mode (concept video 0–3 s and 27–29.6 s): the playing cover's colours
/// as five blurred fields that drift, with big lyrics and nothing else.
/// Floods out of the cover in a circle; tap or swipe down to leave.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show Lyrics;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';

import 'parts.dart';
import 'covers.dart' show coverColorsFor, coverLookReadyProvider;
import 'lyrics_prefs.dart';
import 'playing_backend.dart';

/// Work counters for the performance test (how many times each piece ran).
@visibleForTesting
class CalmCounters {
  static int lyricsBuilds = 0; // _CalmLyrics.build
  static int lyricsLayouts = 0; // TextPainter layouts of lyric lines
  static int fieldsPaints = 0; // colour-field painter paint()
  static void reset() => lyricsBuilds = lyricsLayouts = fieldsPaints = 0;
}

/// Opens Calm mode with the colours flooding out from [origin] (global).
Future<void> openCalm(BuildContext context, {Offset? origin, double startRadius = 0}) =>
    Navigator.of(context).push<void>(CalmRoute(origin: origin, startRadius: startRadius));

/// Circle flood: `clip-path: circle()` from the cover outwards over 0.9 s
/// power2.inOut (finale.html), gathered back into the cover on the way out.
class CalmRoute extends PageRoute<void> {
  CalmRoute({this.origin, this.startRadius = 0});
  final Offset? origin;
  final double startRadius;

  @override
  bool get opaque => false;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => SereneMotion.colour;
  @override
  Duration get reverseTransitionDuration => SereneMotion.leaveFor(SereneMotion.colour);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => const Material(type: MaterialType.transparency, child: CalmModePage());

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final a = CurvedAnimation(parent: animation, curve: SereneMotion.move);
    return AnimatedBuilder(
      animation: a,
      child: child,
      builder: (context, child) {
        if (a.value >= 1) return child!;
        final size = MediaQuery.sizeOf(context);
        final o = origin ?? size.center(Offset.zero);
        final far = [Offset.zero, Offset(size.width, 0), Offset(0, size.height), Offset(size.width, size.height)]
            .map((p) => (p - o).distance)
            .reduce(math.max);
        final r = ui.lerpDouble(startRadius, far, a.value)!;
        return ClipPath(clipper: _CircleClip(o, r), child: child);
      },
    );
  }
}

class _CircleClip extends CustomClipper<Path> {
  _CircleClip(this.c, this.r);
  final Offset c;
  final double r;
  @override
  Path getClip(Size size) => Path()..addOval(Rect.fromCircle(center: c, radius: r));
  @override
  bool shouldReclip(_CircleClip old) => old.c != c || old.r != r;
}

class CalmModePage extends ConsumerStatefulWidget {
  const CalmModePage({super.key, this.animate = true, this.blobs = true});

  /// Drift the colour fields (off in tests and screenshots).
  final bool animate;

  /// Also draw the five blurred colour fields (on top of the ambience).
  final bool blobs;

  @override
  ConsumerState<CalmModePage> createState() => _CalmModePageState();
}

class _CalmModePageState extends ConsumerState<CalmModePage> with SingleTickerProviderStateMixin {
  late final _drift = AnimationController(vsync: this, duration: const Duration(milliseconds: 6400)); // ambient loop of the colour fields, not a transition
  // The song position for the ambience's beat, updated from each snapshot.
  final _pos = ValueNotifier<Duration>(Duration.zero);

  @override
  void initState() {
    super.initState();
    // No status bar in Calm mode.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncDrift(ref.read(movingBackgroundProvider));
  }

  /// The colour fields drift only with "Moving background" on; "Remove animations" wins.
  void _syncDrift(bool moving) {
    if (!moving || !widget.animate || SereneMotion.reduced(context)) {
      _drift.stop();
    } else if (!_drift.isAnimating) {
      _drift.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _drift.dispose();
    _pos.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = snapshotOf(ref);
    final t = s.track;
    ref.watch(coverLookReadyProvider);
    final look = lookFor(t);
    final colors = coverColorsFor(ref, t);
    final moving = ref.watch(movingBackgroundProvider);
    _syncDrift(moving);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _pos.value = s.position;
    });
    final contrast = ref.watch(lyricsHighContrastProvider);
    return Semantics(
      label: 'Calm mode. Tap to leave.',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context).maybePop(),
        onVerticalDragEnd: (d) {
          if ((d.primaryVelocity ?? 0) > 300) Navigator.of(context).maybePop();
        },
        child: LayoutBuilder(builder: (context, c) {
          final extra = math.max(0.0, c.maxHeight / dp(1) - 1920);
          return TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: look.calmBase),
            duration: SereneMotion.colour,
            curve: SereneMotion.enter,
            // The layers are passed as `child`, so easing the base colour repaints
            // one ColoredBox and rebuilds nothing.
            builder: (context, base, layers) => ColoredBox(color: base!, child: layers),
            child: Stack(children: [
              // The design system's calm ambience, at the very back.
              Positioned.fill(
                child: SereneAmbience(colors: colors, playing: s.playing, moving: moving, bpm: t?.bpm, position: _pos, style: SereneAmbienceStyle.calm),
              ),
              if (widget.blobs) Positioned.fill(child: _Fields(look: look, drift: _drift, extra: extra)),
              // High contrast (#92): a soft dark band behind the lyric block (static, so its own layer).
              if (contrast)
                Positioned(
                  left: 0,
                  right: 0,
                  top: dp(440 + extra * 0.3),
                  bottom: 0,
                  child: const IgnorePointer(child: RepaintBoundary(child: _CalmScrim())),
                ),
              Positioned(
                left: dp(90),
                width: dp(900),
                top: dp(520 + extra * 0.3),
                bottom: 0,
                child: _CalmLyrics(snapshot: s),
              ),
            ]),
          );
        }),
      ),
    );
  }
}

/// The soft dark band behind high-contrast lyrics: clear at the top edge,
/// then a gentle dark wash down to the bottom of the screen.
class _CalmScrim extends StatelessWidget {
  const _CalmScrim();

  @override
  Widget build(BuildContext context) => DecoratedBox(
        key: ValueKey('calm-scrim'),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [SereneColors.transparent, SereneColors.shadow45, SereneColors.shadow45],
            stops: [0, 0.18, 1],
          ),
        ),
      );
}

/// Three soft colour fields (`.op-blob`, softened like a 140 px blur) drifting slowly.
///
/// Speed: the first version blurred a whole screen-sized layer with a 140 dp
/// Gaussian every frame; the second drew five radial-gradient circles with a
/// new shader each frame (five huge overlapping fills). Now there are three
/// fields, and each is one `drawImageRect` of a soft white disc made once (a
/// small image with the fade-out built in), tinted with a colour filter. The
/// GPU only samples a texture: no shader is built per frame, no saveLayer, no
/// blur. One boundary, one painter repainted from the drift animation only.
class _Fields extends StatefulWidget {
  const _Fields({required this.look, required this.drift, required this.extra});
  final CoverLook look;
  final Animation<double> drift;
  final double extra;

  // left, top, size, drift x, drift y, colour index (open.html, trimmed to three).
  static const blobs = [
    (-300.0, -200.0, 1100.0, 140.0, 90.0, 0),
    (500.0, -120.0, 800.0, -120.0, 140.0, 1),
    (-160.0, 1000.0, 1300.0, 120.0, -90.0, 2),
  ];

  @override
  State<_Fields> createState() => _FieldsState();
}

class _FieldsState extends State<_Fields> {
  ui.Image? _disc;

  @override
  void initState() {
    super.initState();
    _disc = _makeDisc();
  }

  @override
  void dispose() {
    _disc?.dispose();
    super.dispose();
  }

  /// A white disc, solid in the middle and fading out to nothing at the edge,
  /// drawn once. (Falls back to null, and the painter builds a gradient, if the
  /// platform can't make an image synchronously.)
  static ui.Image? _makeDisc() {
    try {
      const n = 256.0;
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      canvas.drawCircle(
        const Offset(n / 2, n / 2),
        n / 2,
        Paint()..shader = ui.Gradient.radial(const Offset(n / 2, n / 2), n / 2, _discColors, _discStops),
      );
      final pic = rec.endRecording();
      final img = pic.toImageSync(n.toInt(), n.toInt());
      pic.dispose();
      return img;
    } catch (_) {
      return null;
    }
  }

  // Solid to 55 % of the radius, half at 72 %, clear at the edge.
  static const _discColors = [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x80FFFFFF), Color(0x00FFFFFF)];
  static const _discStops = [0.0, 0.55, 0.72, 1.0];
  static const _reach = 1.4; // disc radius as a multiple of the field's radius

  static List<Color> _three(CoverLook look) {
    final c = look.calmBlobs;
    // The bottom field carries the cover's accent over its dark colour.
    return [c[0], c[1], Color.lerp(c[2], c[3], 0.6)!];
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        key: const ValueKey('calm-fields'),
        child: TweenAnimationBuilder<_Colours>(
          tween: _ColoursTween(end: _Colours(_three(widget.look))),
          duration: SereneMotion.colour,
          curve: SereneMotion.enter,
          builder: (_, cols, _) => CustomPaint(
            painter: _FieldsPainter(cols: cols.list, drift: widget.drift, extra: widget.extra, disc: _disc),
            size: Size.infinite,
          ),
        ),
      );
}

/// The field colours, so they can ease from one cover to the next.
class _Colours {
  const _Colours(this.list);
  final List<Color> list;
}

class _ColoursTween extends Tween<_Colours> {
  _ColoursTween({super.end});
  @override
  _Colours lerp(double t) {
    final a = begin, b = end!;
    if (a == null || a.list.length != b.list.length) return b;
    return _Colours([for (var i = 0; i < b.list.length; i++) Color.lerp(a.list[i], b.list[i], t)!]);
  }
}

class _FieldsPainter extends CustomPainter {
  _FieldsPainter({required this.cols, required this.drift, required this.extra, required this.disc}) : super(repaint: drift) {
    // One tinted paint per field, made when the painter is (not every frame).
    _paints = [
      for (final c in cols)
        Paint()
          ..filterQuality = FilterQuality.low
          ..colorFilter = ColorFilter.mode(c, BlendMode.srcIn),
    ];
  }
  final List<Color> cols;
  final Animation<double> drift;
  final double extra;
  final ui.Image? disc;
  late final List<Paint> _paints;

  @override
  void paint(Canvas canvas, Size size) {
    CalmCounters.fieldsPaints++;
    final k = Curves.easeInOutSine.transform(drift.value); // ambient loop easing, not a transition
    final src = disc == null ? null : Rect.fromLTWH(0, 0, disc!.width.toDouble(), disc!.height.toDouble());
    for (final b in _Fields.blobs) {
      final r = dp(b.$3) / 2;
      final c = Offset(dp(b.$1 + b.$4 * k) + r, dp(b.$2 + (b.$2 > 900 ? extra : 0) + b.$5 * k) + r);
      final outer = r * _FieldsState._reach;
      final dst = Rect.fromCircle(center: c, radius: outer);
      if (!dst.overlaps(Offset.zero & size)) continue;
      if (src != null) {
        canvas.drawImageRect(disc!, src, dst, _paints[b.$6]);
      } else {
        final color = cols[b.$6];
        canvas.drawCircle(
          c,
          outer,
          Paint()
            ..shader = ui.Gradient.radial(
              c,
              outer,
              [color, color, color.withValues(alpha: color.a * 0.5), color.withValues(alpha: 0)],
              _FieldsState._discStops,
            ),
        );
      }
    }
  }

  @override
  bool shouldRepaint(_FieldsPainter old) => old.cols != cols || old.extra != extra || old.disc != disc;
}

/// The lyrics glide upward with the song, as in the concept video
/// (open.html `#op-lyrics`: one dim line above, the current one at full ink,
/// the next two at half; the block drifts up linearly while a line plays).
/// The current line sits in the second slot when it starts and has risen
/// by one line's height when the next begins, so there are no jumps.
/// Without synced lyrics the title and artist stand still.
class _CalmLyrics extends ConsumerStatefulWidget {
  const _CalmLyrics({required this.snapshot});
  final PlayerSnapshot snapshot;

  static TextStyle get style => TextStyle(
    fontFamily: SereneType.row.fontFamily,
    fontSize: dp(76),
    fontWeight: FontWeight.w700,
    height: 1.18,
    letterSpacing: dp(76 * -0.02),
    color: SereneColors.ink,
    shadows: [Shadow(color: SereneColors.calmTextShadow, offset: Offset(0, dp(2)), blurRadius: dp(30))],
  );

  /// Solid white with a stronger shadow, for the high-contrast option.
  static TextStyle get contrastStyle => style.copyWith(
    color: SereneColors.white,
    shadows: [
      Shadow(color: SereneColors.shadow55, offset: Offset(0, dp(2)), blurRadius: dp(14)),
      Shadow(color: SereneColors.shadow45, offset: Offset(0, dp(4)), blurRadius: dp(40)),
    ],
  );

  @override
  ConsumerState<_CalmLyrics> createState() => _CalmLyricsState();
}

class _CalmLyricsState extends ConsumerState<_CalmLyrics> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _y = ValueNotifier<double>(0);

  // Song clock: the last reported position, run forward while playing.
  Duration _basePos = Duration.zero;
  final _since = Stopwatch();
  bool _playing = false;

  // Layout of the current lyrics (set in build, read by the ticker).
  Lyrics? _lyrics;
  List<double> _tops = const [];
  (Lyrics?, int, TextStyle, double, TextScaler, String)? _topsFor; // what _tops was measured for
  int? _line;
  double? _shown;
  Duration _lastTick = Duration.zero;

  @override
  void initState() {
    super.initState();
    _take(widget.snapshot);
  }

  @override
  void didUpdateWidget(_CalmLyrics old) {
    super.didUpdateWidget(old);
    _take(widget.snapshot);
  }

  void _take(PlayerSnapshot s) {
    _basePos = s.position;
    _since
      ..reset()
      ..start();
    _playing = s.playing;
    _wake();
  }

  void _wake() {
    if (!_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  int _offsetMs = 0;

  Duration get _now {
    if (!_playing) return _basePos;
    // Run on for at most 1.5 s past the last report, so a stalled player can't drift us.
    final run = math.min(_since.elapsedMilliseconds, 1500);
    return _basePos + Duration(milliseconds: run); // a position, not motion
  }

  /// Where the block should sit for song position [pos], and which line is current.
  (double, int?) _target(Duration pos) {
    final l = _lyrics;
    if (l == null || l.synced.isEmpty || _tops.length != l.synced.length) return (0, null);
    pos = lyricsClock(pos, _offsetMs);
    final i = ref.read(playingBackendProvider).lyricsLineAt(l, pos);
    if (i == null || i < 0) return (0, null);
    if (i == 0) return (0, 0);
    // Line i-1 sits at the top when line i starts; the block glides until line i is at the top.
    final start = l.synced[i].startMs.toInt();
    final next = i + 1 < l.synced.length ? l.synced[i + 1].startMs.toInt() : null;
    final f = next == null || next <= start ? 0.0 : ((pos.inMilliseconds - start) / (next - start)).clamp(0.0, 1.0);
    return (-(_tops[i - 1] + (_tops[i] - _tops[i - 1]) * f), i);
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final (target, line) = _target(_now);
    final shown = _shown;
    if (shown == null) {
      _shown = target;
    } else {
      // Ease toward the target: steady while the song runs, soft after a seek.
      final k = 1 - math.exp(-6 * dt.clamp(0.0, 0.1));
      _shown = shown + (target - shown) * k;
    }
    _y.value = _shown!;
    if (line != _line) setState(() => _line = line);
    if (!_playing && (_shown! - target).abs() < 0.5) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _y.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    CalmCounters.lyricsBuilds++;
    final t = widget.snapshot.track;
    final contrast = ref.watch(lyricsHighContrastProvider);
    final style = contrast ? _CalmLyrics.contrastStyle : _CalmLyrics.style;
    final offset = t == null ? 0 : ref.watch(lyricsOffsetProvider(t.id));
    if (offset != _offsetMs) {
      _offsetMs = offset;
      _shown = null;
      WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _wake() : null);
    }
    final Lyrics? l = t == null ? null : ref.watch(lyricsProvider(t.id)).value;
    final synced = l != null && l.synced.isNotEmpty;
    final texts = synced
        ? [for (final s in l.synced) s.text.isEmpty ? '…' : s.text]
        : [t?.title ?? 'Nothing playing', if (t != null) t.artistDisplay];
    return LayoutBuilder(builder: (context, c) {
      // Line positions only change with the text, style, width or text scale, so
      // they are measured once and kept (not on every player update).
      final scaler = MediaQuery.textScalerOf(context);
      final List<double> tops;
      if (_topsFor != null && identical(_topsFor!.$1, synced ? l : null) && _topsFor!.$2 == texts.length && _topsFor!.$3 == style && _topsFor!.$4 == c.maxWidth && _topsFor!.$5 == scaler && (synced || _topsFor!.$6 == texts.join('\n'))) {
        tops = _tops;
      } else {
        tops = <double>[];
        final gap = dp(44);
        var y = 0.0;
        for (final text in texts) {
          tops.add(y);
          final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: scaler)..layout(maxWidth: c.maxWidth);
          y += tp.height + gap;
          CalmCounters.lyricsLayouts++;
          tp.dispose();
        }
        _topsFor = (synced ? l : null, texts.length, style, c.maxWidth, scaler, synced ? '' : texts.join('\n'));
      }
      final changed = !identical(_lyrics, synced ? l : null) || _tops.length != tops.length;
      _lyrics = synced ? l : null;
      _tops = tops;
      if (changed) {
        _shown = null;
        if (synced) {
          final (_, line) = _target(_now);
          _line = line;
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _wake() : null);
      }
      final cur = synced ? _line : 0;
      double opacityOf(int k) {
        if (!synced) return k == 0 ? 1 : 0.5;
        final i = cur ?? -1;
        // Current clear, the next two soft, the one just sung faded.
        final soft = contrast ? 0.7 : 0.5;
        if (k == i) return 1;
        if (k > i && k <= i + 2) return soft;
        if (k == i - 1) return 0.22;
        if (i < 0 && k <= 2) return soft;
        return 0;
      }

      // No whole-block Opacity fade on opening: the circle flood already reveals
      // the block, and an Opacity over a moving block meant a saveLayer per frame.
      return ValueListenableBuilder<double>(
        valueListenable: _y,
        builder: (context, dy, block) {
          final off = synced ? (_shown == null ? _target(_now).$1 : dy) : 0.0;
          // The block is laid out once per line change and only slid each frame.
          return Transform.translate(offset: Offset(0, off), child: block);
        },
        child: RepaintBoundary(
          key: const ValueKey('calm-lyrics-block'),
          child: Stack(clipBehavior: Clip.none, children: [
            for (var k = 0; k < texts.length; k++)
              // Only lines near the current one can be seen.
              if (!synced || (k >= (cur ?? 0) - 3 && k <= (cur ?? 0) + 6))
                Positioned(
                  left: 0,
                  width: c.maxWidth,
                  top: tops[k],
                  child: AnimatedOpacity(
                    opacity: opacityOf(k),
                    duration: SereneMotion.medium,
                    curve: SereneMotion.enter,
                    child: Text(texts[k], style: style),
                  ),
                ),
          ]),
        ),
      );
    });
  }
}
