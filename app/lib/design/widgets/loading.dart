import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../fit.dart';
import '../tokens.dart';
import 'buttons.dart';

// Loading and empty (design/MOTION.md section 9, #85, #89, #160-#164).

// ---------------------------------------------------------------------------
// Skeleton
// ---------------------------------------------------------------------------

/// A group of skeleton shapes sharing **one** sweep (#85, #161): a slow, faint band
/// (1.5 s, ink at 4 to 8%) passes over every shape inside at once. One animation and
/// one shader for the whole group, however many rows it holds, so a full screen of
/// skeletons costs the same as one bar.
///
/// Fill [child] with [SereneSkeletonShape]s, [SereneSkeletonRow]s and
/// [SereneSkeletonTile]s. Shapes are round covers (circles) and pill bars; never
/// rounded rectangles. With "remove animations" there is no sweep, just the faint fill.
/// The whole group is hidden from screen readers.
///
/// ```dart
/// SereneSkeleton(child: Column(children: [for (var i = 0; i < 6; i++) const SereneSkeletonRow()]))
/// ```
class SereneSkeleton extends StatefulWidget {
  const SereneSkeleton({super.key, required this.child});
  final Widget child;

  /// One pass of the sweep.
  static const Duration sweep = Duration(milliseconds: 1500);

  /// Resting fill (ink at 4%) and the brightest part of the sweep (ink at 8%).
  static const double baseAlpha = 0.04;
  static const double peakAlpha = 0.08;

  @override
  State<SereneSkeleton> createState() => _SereneSkeletonState();
}

class _SereneSkeletonState extends State<SereneSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: SereneSkeleton.sweep);
  bool _reduced = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = SereneMotion.reduced(context);
    if (reduced) {
      _c.stop();
      _c.value = 0;
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
    _reduced = reduced;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = SereneColors.ink.withValues(alpha: SereneSkeleton.baseAlpha);
    final peak = SereneColors.ink.withValues(alpha: SereneSkeleton.peakAlpha);
    return ExcludeSemantics(
      child: _SkeletonScope(
        child: AnimatedBuilder(
          animation: _c,
          child: RepaintBoundary(child: widget.child),
          builder: (context, child) => ShaderMask(
            blendMode: BlendMode.srcIn,
            shaderCallback: (bounds) {
              if (_reduced) return LinearGradient(colors: [base, base]).createShader(bounds);
              return LinearGradient(
                begin: const Alignment(-1, -0.25),
                end: const Alignment(1, 0.25),
                colors: [base, peak, base],
                stops: const [0.3, 0.5, 0.7],
                transform: _Slide(-1 + 2 * _c.value),
              ).createShader(bounds);
            },
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Moves the gradient sideways by [percent] of the width.
class _Slide extends GradientTransform {
  const _Slide(this.percent);
  final double percent;
  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) => Matrix4.translationValues(bounds.width * percent, 0, 0);
}

class _SkeletonScope extends InheritedWidget {
  const _SkeletonScope({required super.child});
  static bool inside(BuildContext context) => context.getInheritedWidgetOfExactType<_SkeletonScope>() != null;
  @override
  bool updateShouldNotify(_SkeletonScope old) => false;
}

/// One skeleton shape: a circle (a cover) or a pill bar (a line of text). Inside a
/// [SereneSkeleton] it takes the group's sweep; on its own it is a plain faint fill.
/// [strength] (0 to 1) dims a shape against the others, for example a tile body.
class SereneSkeletonShape extends StatelessWidget {
  const SereneSkeletonShape.circle({super.key, required double size, this.strength = 1})
      : width = size,
        height = size,
        circle = true;
  const SereneSkeletonShape.bar({super.key, this.width, required this.height, this.strength = 1}) : circle = false;

  /// Null width fills the space it is given.
  final double? width;
  final double height;
  final bool circle;
  final double strength;

  @override
  Widget build(BuildContext context) {
    // Inside the group the shader supplies the colour, so paint opaque white (srcIn keeps
    // only the shape). On its own, paint the faint ink itself.
    final inGroup = _SkeletonScope.inside(context);
    final color = inGroup ? Colors.white.withValues(alpha: strength) : SereneColors.ink.withValues(alpha: SereneSkeleton.baseAlpha * strength);
    return SizedBox(
      width: width,
      height: height,
      child: DecoratedBox(
        decoration: circle
            ? BoxDecoration(shape: BoxShape.circle, color: color)
            : BoxDecoration(borderRadius: SereneRadii.pill, color: color),
      ),
    );
  }
}

/// A skeleton the shape of a `MediaRow` / `TrackRow` (a round cover, a title bar and a
/// shorter second line), at the big sizes: 72 real dp tall, 56 real dp cover. Put
/// several inside one [SereneSkeleton].
class SereneSkeletonRow extends StatelessWidget {
  const SereneSkeletonRow({super.key, this.compact = false, this.cover = true, this.trailing = false});

  /// 64 real dp tall like a compact row.
  final bool compact;

  /// A round cover at the start (default).
  final bool cover;

  /// A short bar at the end, like a duration.
  final bool trailing;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final coverSize = r(compact ? SereneSizes.rowCoverCompact : SereneSizes.rowCover);
    return SizedBox(
      height: r(compact ? SereneSizes.rowHCompact : SereneSizes.rowH),
      child: Row(children: [
        if (cover) ...[SereneSkeletonShape.circle(size: coverSize), SizedBox(width: r(SereneSizes.rowGap))],
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            FractionallySizedBox(widthFactor: 0.62, child: SereneSkeletonShape.bar(height: r(14))),
            SizedBox(height: r(8)),
            FractionallySizedBox(widthFactor: 0.38, child: SereneSkeletonShape.bar(height: r(11))),
          ]),
        ),
        if (trailing) ...[SizedBox(width: r(SereneSizes.rowGap)), SereneSkeletonShape.bar(width: r(32), height: r(11))],
      ]),
    );
  }
}

/// A skeleton the shape of a `MediaTile`: a pill body 64 real dp tall with a 52 real dp
/// cover and two text bars. Put several inside one [SereneSkeleton].
class SereneSkeletonTile extends StatelessWidget {
  const SereneSkeletonTile({super.key});

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    return SizedBox(
      height: r(64),
      child: Stack(children: [
        const Positioned.fill(child: SereneSkeletonShape.bar(height: 0, strength: 0.55)),
        Padding(
          padding: EdgeInsets.fromLTRB(r(6), r(6), r(16), r(6)),
          child: Row(children: [
            SereneSkeletonShape.circle(size: r(52)),
            SizedBox(width: r(12)),
            Expanded(
              child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                FractionallySizedBox(widthFactor: 0.7, child: SereneSkeletonShape.bar(height: r(12))),
                SizedBox(height: r(7)),
                FractionallySizedBox(widthFactor: 0.45, child: SereneSkeletonShape.bar(height: r(10))),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// The 300 / 300 rule
// ---------------------------------------------------------------------------

/// The 300 ms / 300 ms rule (#160). While a [Future] (or a [loading] flag) is not done:
///
/// 1. For the first 300 ms it shows **nothing**: a short wait never gets a loader.
/// 2. After 300 ms it shows [skeleton], and once shown keeps it **at least 300 ms** so
///    it never flashes.
/// 3. When the data is there (and the skeleton has had its 300 ms) it fades to the
///    content over 200 ms (100 ms with "remove animations").
///
/// If the data arrives inside the first 300 ms the content simply appears, with no
/// skeleton and no fade. Content already on screen is never replaced by a skeleton
/// again unless you pass a different future (or flip [loading] on again): late
/// results must not shuffle rows that are showing.
///
/// ```dart
/// SereneLoading<List<Song>>.future(
///   future: songsFuture,
///   skeleton: const SereneSkeleton(child: Column(children: [SereneSkeletonRow(), SereneSkeletonRow()])),
///   builder: (context, songs) => SongList(songs),
/// )
/// // or with a flag from state:
/// SereneLoading.flag(loading: state.loading, builder: (context) => SongList(state.songs))
/// ```
class SereneLoading<T> extends StatefulWidget {
  /// Waits for [future]. A failed future shows [errorBuilder] (nothing if null).
  const SereneLoading.future({
    super.key,
    required Future<T> this.future,
    required Widget Function(BuildContext context, T data) this.builder,
    this.skeleton,
    this.errorBuilder,
  })  : loading = null,
        flagBuilder = null;

  /// Shows [flagBuilder]'s content once [loading] is false.
  const SereneLoading.flag({
    super.key,
    required bool this.loading,
    required Widget Function(BuildContext context) builder,
    this.skeleton,
  })  : future = null,
        builder = null,
        errorBuilder = null,
        flagBuilder = builder;

  final Future<T>? future;
  final bool? loading;
  final Widget Function(BuildContext context, T data)? builder;
  final Widget Function(BuildContext context)? flagBuilder;
  final Widget Function(BuildContext context, Object error)? errorBuilder;

  /// What shows after 300 ms. Default: six [SereneSkeletonRow]s in one [SereneSkeleton].
  final Widget? skeleton;

  /// Nothing shows before this.
  static const Duration delay = Duration(milliseconds: 300);

  /// A skeleton that has shown stays at least this long.
  static const Duration minShow = Duration(milliseconds: 300);

  /// The skeleton fades to the content over this.
  static const Duration fade = Duration(milliseconds: 200);

  @override
  State<SereneLoading<T>> createState() => _SereneLoadingState<T>();
}

enum _Phase { waiting, skeleton, content }

class _SereneLoadingState<T> extends State<SereneLoading<T>> {
  _Phase _phase = _Phase.waiting;
  bool _done = false;
  T? _data;
  Object? _error;
  bool _failed = false;
  bool _skeletonShown = false; // a skeleton was on screen at some point
  bool _minShown = false; // ... and has had its 300 ms
  Timer? _timer; // the 300 ms before the skeleton
  Timer? _minTimer; // the 300 ms the skeleton must stay
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void didUpdateWidget(SereneLoading<T> old) {
    super.didUpdateWidget(old);
    final newFuture = widget.future != null && widget.future != old.future;
    final newFlagLoad = widget.future == null && widget.loading == true && old.loading != true;
    final flagDone = widget.future == null && widget.loading == false && old.loading != false;
    if (newFuture || newFlagLoad) {
      _begin();
    } else if (flagDone) {
      _finish();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _minTimer?.cancel();
    super.dispose();
  }

  void _begin() {
    _timer?.cancel();
    _minTimer?.cancel();
    final gen = ++_generation;
    // Content already on screen stays (with its old data) while a new load runs: a late
    // result must not blank or shuffle what is showing.
    final keep = _phase == _Phase.content && !_failed;
    _done = false;
    _failed = false;
    _error = null;
    if (!keep) {
      _data = null;
      _phase = _Phase.waiting;
      _skeletonShown = false;
      _minShown = false;
    }
    final f = widget.future;
    if (f == null) {
      if (widget.loading != true) {
        _done = true;
        _phase = _Phase.content;
        return;
      }
    } else {
      f.then((v) {
        if (!mounted || gen != _generation) return;
        _data = v;
        _finish();
      }, onError: (Object e) {
        if (!mounted || gen != _generation) return;
        _error = e;
        _failed = true;
        _finish();
      });
    }
    if (keep) return;
    _timer = Timer(SereneLoading.delay, () {
      if (!mounted || gen != _generation || _done) return;
      setState(() {
        _phase = _Phase.skeleton;
        _skeletonShown = true;
      });
      _minTimer = Timer(SereneLoading.minShow, () {
        if (!mounted || gen != _generation) return;
        _minShown = true;
        if (_done) setState(() => _phase = _Phase.content);
      });
    });
  }

  void _finish() {
    _done = true;
    _timer?.cancel();
    if (_phase == _Phase.waiting) {
      // Under 300 ms: no loader was ever shown, so the content just appears.
      setState(() => _phase = _Phase.content);
      return;
    }
    if (_phase == _Phase.content) {
      // A refresh finished behind content that was already showing: swap the data in place.
      setState(() {});
      return;
    }
    // A skeleton is showing: leave it once it has had its 300 ms (the min-show timer
    // does that if it is still running).
    if (_minShown) setState(() => _phase = _Phase.content);
  }

  Widget _content(BuildContext context) {
    if (_failed) return widget.errorBuilder?.call(context, _error!) ?? const SizedBox.shrink();
    if (widget.future != null) return widget.builder!(context, _data as T);
    return widget.flagBuilder!(context);
  }

  @override
  Widget build(BuildContext context) {
    final reduced = SereneMotion.reduced(context);
    final Widget child = switch (_phase) {
      _Phase.waiting => const SizedBox.shrink(key: ValueKey('serene-loading-waiting')),
      _Phase.skeleton => KeyedSubtree(
          key: const ValueKey('serene-loading-skeleton'),
          child: widget.skeleton ?? const SereneSkeleton(child: _DefaultSkeleton()),
        ),
      _Phase.content => KeyedSubtree(key: const ValueKey('serene-loading-content'), child: _content(context)),
    };
    // An AnimatedSwitcher entry keeps the duration it was created with, so the skeleton
    // must be created with the fade length for its way out to fade. Waiting to content is
    // instant (no loader was ever shown), and the content never animates again.
    final fades = _phase == _Phase.skeleton || (_phase == _Phase.content && _skeletonShown);
    return AnimatedSwitcher(
      duration: fades ? (reduced ? SereneMotion.fast : SereneLoading.fade) : Duration.zero,
      switchInCurve: Curves.linear,
      switchOutCurve: Curves.linear,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.topCenter,
        children: [...previous, ?current],
      ),
      child: child,
    );
  }
}

class _DefaultSkeleton extends StatelessWidget {
  const _DefaultSkeleton();
  @override
  Widget build(BuildContext context) => Column(children: [for (var i = 0; i < 6; i++) const SereneSkeletonRow()]);
}

// ---------------------------------------------------------------------------
// Empty state
// ---------------------------------------------------------------------------

/// An empty list or page (#89, #164): a soft line of text, one clear button, and a small
/// petal that drifts down once (600 ms) and then rests, tilted so it reads as a petal and not a heart. It never loops. The petal
/// is hidden from screen readers. With "remove animations" it simply rests in place.
///
/// Say what is missing and offer the way out: "No downloads yet. Find something to keep."
///
/// ```dart
/// SereneEmptyState(message: 'No downloads yet. Find something to keep.', actionLabel: 'Browse', onAction: openBrowse)
/// ```
class SereneEmptyState extends StatefulWidget {
  const SereneEmptyState({super.key, required this.message, this.actionLabel, this.onAction});
  final String message;

  /// The one button. Left out (with [onAction]) shows no button.
  final String? actionLabel;
  final VoidCallback? onAction;

  /// The blossom's single drift and turn.
  static const Duration drift = Duration(milliseconds: 1200);

  @override
  State<SereneEmptyState> createState() => _SereneEmptyStateState();
}

class _SereneEmptyStateState extends State<SereneEmptyState> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: SereneEmptyState.drift);
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (SereneMotion.reduced(context)) {
      _c.value = 1;
    } else {
      _c.forward();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final showButton = widget.actionLabel != null && widget.onAction != null;
    final content = Padding(
        padding: EdgeInsets.symmetric(horizontal: r(32), vertical: r(24)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ExcludeSemantics(
            child: AnimatedBuilder(
              animation: _c,
              builder: (context, _) {
                final t = SereneMotion.move.transform(_c.value);
                return Opacity(
                  opacity: SereneMotion.enter.transform((_c.value * 3).clamp(0.0, 1.0)),
                  child: Transform.translate(
                    offset: Offset(0, r(-8) * (1 - t)),
                    child: Transform.rotate(angle: -10 * math.pi / 180 * (1 - t), child: CustomPaint(key: const Key('emptyStatePetal'), size: Size.square(r(56)), painter: const _PetalPainter())),
                  ),
                );
              },
            ),
          ),
          SizedBox(height: r(20)),
          Text(widget.message, textAlign: TextAlign.center, style: SereneType.row.copyWith(color: SereneColors.ink2)),
          if (showButton) ...[
            SizedBox(height: r(24)),
            PrimaryButton(label: widget.actionLabel!, onPressed: widget.onAction, height: r(SereneSizes.pillButton)),
          ],
        ]),
    );
    // Short on room: scroll rather than overflow. With unbounded height there is nothing to fit.
    return LayoutBuilder(
      builder: (context, box) => box.hasBoundedHeight
          ? SingleChildScrollView(child: ConstrainedBox(constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth), child: Center(child: content)))
          : Center(child: content),
    );
  }
}

/// The Serene blossom, five outer petals with the same outline `SereneBloomPainter`
/// draws (numbers copied from launch.dart, which keeps them private), turned -10 degrees
/// like the logo. A faint ink fill with a soft outline at about 30%, so the petals read apart.
class _PetalPainter extends CustomPainter {
  const _PetalPainter();

  static const double _alpha = 0.30;

  static Path _build() {
    // M0,y0 C x1,y1 x2,y2 x3,y3 C x4,y4 x5,y5 0,y6 and its mirror (see launch.dart).
    return Path()
      ..moveTo(0, -10)
      ..cubicTo(-26, -14, -44, -50, -33, -77)
      ..cubicTo(-25, -93, -8, -93, 0, -80)
      ..cubicTo(8, -93, 25, -93, 33, -77)
      ..cubicTo(44, -50, 26, -14, 0, -10)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final path = _build();
    final k = math.min(size.width, size.height) / 2 / 93;
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(k);
    canvas.rotate(-10 * math.pi / 180);
    final fill = Paint()..color = SereneColors.ink.withValues(alpha: 0.12);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeJoin = StrokeJoin.round
      ..color = SereneColors.ink.withValues(alpha: _alpha);
    for (var i = 0; i < 5; i++) {
      canvas.save();
      canvas.rotate(72 * i * math.pi / 180);
      canvas.drawPath(path, fill);
      canvas.drawPath(path, line);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_PetalPainter old) => false;
}
