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
import 'covers.dart' show coverLookReadyProvider;
import 'playing_backend.dart';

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
  Duration get transitionDuration => const Duration(milliseconds: 900);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 700);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) => const Material(type: MaterialType.transparency, child: CalmModePage());

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final a = CurvedAnimation(parent: animation, curve: SereneMotion.power2InOut);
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
  const CalmModePage({super.key, this.animate = true});

  /// Drift the colour fields (off in tests and screenshots).
  final bool animate;

  @override
  ConsumerState<CalmModePage> createState() => _CalmModePageState();
}

class _CalmModePageState extends ConsumerState<CalmModePage> with SingleTickerProviderStateMixin {
  late final _drift = AnimationController(vsync: this, duration: const Duration(milliseconds: 6400));

  @override
  void initState() {
    super.initState();
    if (widget.animate) _drift.repeat(reverse: true);
    // No status bar in Calm mode.
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = snapshotOf(ref);
    final t = s.track;
    ref.watch(coverLookReadyProvider);
    final look = lookFor(t);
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
            curve: SereneMotion.power2InOut,
            builder: (context, base, _) => ColoredBox(
              color: base!,
              child: Stack(children: [
                Positioned.fill(child: _Fields(look: look, drift: _drift, extra: extra)),
                Positioned(
                  left: dp(90),
                  width: dp(900),
                  top: dp(520 + extra * 0.3),
                  bottom: 0,
                  child: _CalmLyrics(snapshot: s),
                ),
              ]),
            ),
          );
        }),
      ),
    );
  }
}

/// Five blurred colour fields (`.op-blob`, blur 140 px) drifting slowly.
class _Fields extends StatelessWidget {
  const _Fields({required this.look, required this.drift, required this.extra});
  final CoverLook look;
  final Animation<double> drift;
  final double extra;

  // left, top, size, drift x, drift y, colour index (open.html).
  static const _blobs = [
    (-300.0, -200.0, 1100.0, 140.0, 90.0, 0),
    (500.0, -120.0, 800.0, -120.0, 140.0, 1),
    (-220.0, 1000.0, 1200.0, 100.0, -60.0, 2),
    (420.0, 1040.0, 760.0, -160.0, -110.0, 3),
    (-100.0, 1420.0, 520.0, 120.0, -80.0, 4),
  ];

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: ImageFiltered(
          imageFilter: ui.ImageFilter.blur(sigmaX: dp(140), sigmaY: dp(140), tileMode: TileMode.decal),
          child: AnimatedBuilder(
            animation: drift,
            builder: (context, _) {
              final k = Curves.easeInOutSine.transform(drift.value);
              return Stack(clipBehavior: Clip.none, children: [
                for (final b in _blobs)
                  Positioned(
                    left: dp(b.$1 + b.$4 * k),
                    top: dp(b.$2 + (b.$2 > 900 ? extra : 0) + b.$5 * k),
                    width: dp(b.$3),
                    height: dp(b.$3),
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: look.calmBlobs[b.$6]),
                      duration: SereneMotion.colour,
                      curve: SereneMotion.power2InOut,
                      builder: (_, col, _) => DecoratedBox(decoration: BoxDecoration(color: col, shape: BoxShape.circle)),
                    ),
                  ),
              ]);
            },
          ),
        ),
      );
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

  static final style = TextStyle(
    fontFamily: SereneType.row.fontFamily,
    fontSize: dp(76),
    fontWeight: FontWeight.w700,
    height: 1.18,
    letterSpacing: dp(76 * -0.02),
    color: SereneColors.ink,
    shadows: [Shadow(color: SereneColors.calmTextShadow, offset: Offset(0, dp(2)), blurRadius: dp(30))],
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

  Duration get _now {
    if (!_playing) return _basePos;
    // Run on for at most 1.5 s past the last report, so a stalled player can't drift us.
    final run = math.min(_since.elapsedMilliseconds, 1500);
    return _basePos + Duration(milliseconds: run);
  }

  /// Where the block should sit for song position [pos], and which line is current.
  (double, int?) _target(Duration pos) {
    final l = _lyrics;
    if (l == null || l.synced.isEmpty || _tops.length != l.synced.length) return (0, null);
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
    final t = widget.snapshot.track;
    final style = _CalmLyrics.style;
    final Lyrics? l = t == null ? null : ref.watch(lyricsProvider(t.id)).value;
    final synced = l != null && l.synced.isNotEmpty;
    final texts = synced
        ? [for (final s in l.synced) s.text.isEmpty ? '…' : s.text]
        : [t?.title ?? 'Nothing playing', if (t != null) t.artistDisplay];
    return LayoutBuilder(builder: (context, c) {
      final gap = dp(44);
      final tops = <double>[];
      var y = 0.0;
      for (final text in texts) {
        tops.add(y);
        final tp = TextPainter(text: TextSpan(text: text, style: style), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context))
          ..layout(maxWidth: c.maxWidth);
        y += tp.height + gap;
        tp.dispose();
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
        if (k == i) return 1;
        if (k >= i - 1 && k <= i + 2) return 0.5;
        if (i < 0 && k <= 2) return 0.5;
        return 0;
      }

      return TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 1200),
        curve: Curves.easeOut,
        builder: (context, fade, child) => Opacity(opacity: fade, child: child),
        child: ValueListenableBuilder<double>(
          valueListenable: _y,
          builder: (context, dy, _) {
            final off = synced ? (_shown == null ? _target(_now).$1 : dy) : 0.0;
            return Stack(clipBehavior: Clip.none, children: [
              for (var k = 0; k < texts.length; k++)
                if (tops[k] + off > -dp(600) && tops[k] + off < c.maxHeight + dp(200))
                  Positioned(
                    left: 0,
                    width: c.maxWidth,
                    top: tops[k] + off,
                    child: AnimatedOpacity(
                      opacity: opacityOf(k),
                      duration: const Duration(milliseconds: 700),
                      curve: SereneMotion.power2InOut,
                      child: Text(texts[k], style: style),
                    ),
                  ),
            ]);
          },
        ),
      );
    });
  }
}
