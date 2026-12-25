/// Small pieces shared by the Playing screens.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/foundation.dart' show ValueListenable, visibleForTesting;
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show ContextType, PlayContext, RepeatMode, Track;
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';

import 'icons.dart';
import 'covers.dart' show demoCoverName;
import 'playing_backend.dart';

/// Latest snapshot or an empty one.
PlayerSnapshot snapshotOf(WidgetRef ref) =>
    ref.watch(playerSnapshotProvider).value ?? const PlayerSnapshot();

/// Song length from the snapshot, else from the track.
Duration? durationOf(PlayerSnapshot s) =>
    s.duration ?? (s.track?.durationMs == null ? null : Duration(milliseconds: s.track!.durationMs!.toInt())); // a song length, not motion

/// 0..1 through the song.
double progressOf(PlayerSnapshot s) {
  final total = durationOf(s)?.inMilliseconds ?? 0;
  return total > 0 ? (s.position.inMilliseconds / total).clamp(0.0, 1.0) : 0.0;
}

/// Heart button; amber when liked.
class LikeButton extends ConsumerWidget {
  const LikeButton({super.key, required this.trackId, this.size});
  final String trackId;
  final double? size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(trackLikedProvider(trackId)).value ?? false;
    final s = size ?? SereneSpace.roundBtn;
    return Semantics(
      button: true,
      label: liked ? 'Unlike' : 'Like',
      child: PressableSurface(
        circle: true,
        width: s,
        height: s,
        alignment: Alignment.center,
        color: SereneColors.fill,
        onTap: () => toggleLike(ref, trackId, liked),
        child: PIcon(liked ? PIcons.heartFilled : PIcons.heart, size: s * 0.42, color: liked ? SereneColors.amber : SereneColors.ink2),
      ),
    );
  }
}

Future<void> toggleLike(WidgetRef ref, String trackId, bool liked) async {
  final page = ref.context;
  final all = ProviderScope.containerOf(page, listen: false);
  try {
    await all.read(playingBackendProvider).setLiked(trackId, !liked);
  } catch (_) {
    if (page.mounted) showSereneMessage(page, liked ? "Couldn't unlike this song." : "Couldn't like this song.");
  }
  all.invalidate(trackLikedProvider(trackId));
}

/// Mockup icon for the repeat mode.
Object repeatSvg(RepeatMode m) => m == RepeatMode.one ? PIcons.repeatOne : PIcons.repeat;

/// "Downloaded", "On this phone" or "Streaming" in small text.
class OriginLine extends ConsumerWidget {
  const OriginLine({super.key, required this.snapshot, this.style});
  final PlayerSnapshot snapshot;
  final TextStyle? style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = snapshot.track;
    if (t == null) return const SizedBox.shrink();
    final downloaded = ref.watch(trackDownloadedProvider(t.id)).value ?? false;
    final text = snapshot.buffering
        ? 'Buffering'
        : t.isLocal
            ? 'On this phone'
            : downloaded
                ? 'Downloaded, plays offline'
                : 'Streaming';
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (downloaded && !snapshot.buffering) ...[
        const DownloadedMark(),
        SizedBox(width: dp(12)),
      ],
      Text(text, style: style ?? SereneType.caption),
    ]);
  }
}

/// Gentle one-line error.
class GentleError extends StatelessWidget {
  const GentleError(this.message, {super.key, this.big = false});
  final String message;
  final bool big;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        PIcon(PIcons.info, size: dp(big ? 48 : 38), color: SereneColors.ink2),
        SizedBox(width: dp(14)),
        Flexible(
          child: Text(message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: big ? SereneType.row.copyWith(color: SereneColors.ink2) : SereneType.meta),
        ),
      ]);
}

/// The mockups' progress ring: track at ink 14 %, amber arc from 12 o'clock
/// with round caps. [radius] is the circle the stroke is centred on.
class RingPainter extends CustomPainter {
  RingPainter({required this.progress, required this.radius, required this.stroke, this.track = SereneColors.ink14, this.opacity = 1, this.knob = 0});
  final double progress, radius, stroke, opacity;

  /// Diameter of the ink knob drawn at the arc end while seeking (0 = none).
  final double knob;
  final Color track;

  /// Draws one ring frame; shared with [SmoothRing].
  static void draw(
    Canvas canvas,
    Size size, {
    required double progress,
    required double radius,
    required double stroke,
    Color track = SereneColors.ink14,
    double opacity = 1,
    double knob = 0,
  }) {
    if (opacity <= 0) return;
    final c = size.center(Offset.zero);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track.withValues(alpha: track.a * opacity);
    canvas.drawCircle(c, radius, p);
    if (progress <= 0) return;
    p
      ..color = SereneColors.amber.withValues(alpha: opacity)
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(Rect.fromCircle(center: c, radius: radius), -math.pi / 2, 2 * math.pi * progress.clamp(0.0, 1.0), false, p);
    if (knob > 0) {
      final a = -math.pi / 2 + 2 * math.pi * progress.clamp(0.0, 1.0);
      canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * radius, knob / 2, Paint()..color = SereneColors.ink.withValues(alpha: opacity));
    }
  }

  @override
  void paint(Canvas canvas, Size size) =>
      draw(canvas, size, progress: progress, radius: radius, stroke: stroke, track: track, opacity: opacity, knob: knob);

  @override
  bool shouldRepaint(RingPainter old) =>
      old.progress != progress || old.radius != radius || old.stroke != stroke || old.opacity != opacity || old.track != track || old.knob != knob;
}

/// How much thicker the ring gets while it is dragged (10 to 18 mockup px).
const double ringDragThickness = 18 / 10;

/// The Now Playing ring. It moves every frame: a ticker runs the position on
/// between player updates (at most 1.5 s, like Calm), and the painter repaints
/// from a Listenable, so nothing rebuilds. While [drag] is true (the finger is
/// on the ring) the stroke grows to [ringDragThickness] times [stroke], and
/// settles back on release. [seek] (0..1) is where the finger is, shown instead
/// of the song position until the player catches up. With "remove animations"
/// on, the stroke changes at once.
///
/// There is no buffered arc: [PlayerSnapshot] has no buffered position.
class SmoothRing extends StatefulWidget {
  const SmoothRing({super.key, required this.snapshot, required this.radius, required this.stroke, this.opacity = 1, this.knob = 0, this.seek, this.drag});
  final PlayerSnapshot snapshot;
  final double radius;

  /// Resting stroke, in px of this box.
  final double stroke;
  final double opacity;
  final double knob;
  final double? seek;
  final ValueListenable<bool>? drag;

  @override
  State<SmoothRing> createState() => SmoothRingState();
}

class _RingTick extends ChangeNotifier {
  void poke() => notifyListeners();
}

class SmoothRingState extends State<SmoothRing> with SingleTickerProviderStateMixin {
  static const _runOn = Duration(milliseconds: 1500); // run-on cap of the position clock (a timer, not motion)

  late final Ticker _ticker = createTicker(_onTick);
  final _tick = _RingTick();
  Duration? _last;
  double _clock = 0; // seconds, own clock so a restarted ticker doesn't reset it
  Duration _basePos = Duration.zero;
  double _baseAt = 0;
  double _thick = 0; // 0 resting .. 1 dragged (linear; eased when used)
  bool _reduced = false;
  double _progress = 0;
  double _painted = 0; // the progress last painted

  /// The ring's progress now, 0..1. For tests.
  @visibleForTesting
  double get shownProgress => _progress;

  /// The stroke now, in px. For tests.
  @visibleForTesting
  double get shownStroke => _stroke;

  double get _stroke => widget.stroke * (1 + (ringDragThickness - 1) * SereneMotion.enter.transform(_thick));
  bool get _dragging => widget.drag?.value ?? false;

  @override
  void initState() {
    super.initState();
    _basePos = widget.snapshot.position;
    widget.drag?.addListener(_wake);
    _progress = _compute();
    _wake();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = SereneMotion.reduced(context);
    if (!_busy) _ticker.stop();
    if (_busy && !_ticker.isActive) _wake();
  }

  @override
  void didUpdateWidget(SmoothRing oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.drag != widget.drag) {
      oldWidget.drag?.removeListener(_wake);
      widget.drag?.addListener(_wake);
    }
    final s = widget.snapshot, o = oldWidget.snapshot;
    if (s.position != o.position || s.playing != o.playing || s.track?.id != o.track?.id || s.duration != o.duration) {
      final shown = _position();
      final ahead = shown - s.position;
      final same = s.track?.id == o.track?.id;
      // Our run-on is a little ahead of the report: keep going rather than step back.
      if (s.playing && same && ahead > Duration.zero && ahead < const Duration(milliseconds: 400)) { // position tolerance, not motion
        _basePos = shown;
      } else {
        _basePos = s.position;
      }
      _baseAt = _clock;
    }
    _progress = _compute();
    _wake();
    _tick.poke();
  }

  Duration _position() {
    final s = widget.snapshot;
    if (!s.playing) return _basePos;
    final run = Duration(microseconds: ((_clock - _baseAt) * 1e6).round());
    return _basePos + (run > _runOn ? _runOn : run);
  }

  double _compute() {
    final total = durationOf(widget.snapshot)?.inMicroseconds ?? 0;
    if (total <= 0) return 0;
    return (_position().inMicroseconds / total).clamp(0.0, 1.0);
  }

  // With animations removed the ring moves with the player's own updates only.
  bool get _busy => (widget.snapshot.playing && !_reduced) || _dragging || (_dragging ? _thick < 1 : _thick > 0);

  void _wake() {
    if (_reduced) _thick = _dragging ? 1 : 0;
    if (_busy && !_ticker.isActive) {
      _last = null;
      _ticker.start();
    }
    _tick.poke();
  }

  void _onTick(Duration elapsed) {
    final dt = _last == null ? 0.0 : (elapsed - _last!).inMicroseconds / 1e6;
    _last = elapsed;
    _clock += dt;
    final thick = _thick;
    if (_reduced) {
      _thick = _dragging ? 1 : 0;
    } else if (_dragging) {
      _thick = math.min(1, _thick + dt / (SereneMotion.short.inMicroseconds / 1e6));
    } else {
      _thick = math.max(0, _thick - dt / (SereneMotion.leaveFor(SereneMotion.short).inMicroseconds / 1e6));
    }
    _progress = _compute();
    // Under half a pixel looks the same: skip the paint.
    final moved = (_progress - _painted).abs() * 2 * math.pi * widget.radius * MediaQuery.devicePixelRatioOf(context);
    if (_thick != thick || moved >= 0.5) _tick.poke();
    if (!_busy) _ticker.stop();
  }

  @override
  void dispose() {
    widget.drag?.removeListener(_wake);
    _ticker.dispose();
    _tick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _SmoothRingPainter(this, widget.radius, widget.opacity, widget.knob, widget.seek, widget.stroke));
}

class _SmoothRingPainter extends CustomPainter {
  _SmoothRingPainter(this.state, this.radius, this.opacity, this.knob, this.seek, this.baseStroke) : super(repaint: state._tick);
  final SmoothRingState state;
  final double radius, opacity, knob, baseStroke;
  final double? seek;

  @override
  void paint(Canvas canvas, Size size) {
    state._painted = state._progress;
    RingPainter.draw(canvas, size, progress: seek ?? state._progress, radius: radius, stroke: state._stroke, opacity: opacity, knob: knob);
  }

  @override
  bool shouldRepaint(_SmoothRingPainter old) =>
      old.state != state || old.radius != radius || old.opacity != opacity || old.knob != knob || old.seek != seek || old.baseStroke != baseStroke;
}

/// Round cover inside the amber progress ring. [size] is the ring's box;
/// the cover is [coverFraction] of it (Now Playing 760/844, Car 580/660).
class RingCover extends StatelessWidget {
  const RingCover({super.key, required this.snapshot, required this.size, this.stroke = SereneSpace.ringStroke, this.coverFraction = 760 / 844, this.radiusFraction = 412 / 844, this.shadow = const [BoxShadow(color: Color(0x73000000), offset: Offset(0, 40 / 2.7), blurRadius: 80 / 2.7)]});
  final PlayerSnapshot snapshot;
  final double size;
  final double stroke;
  final double coverFraction;
  final double radiusFraction;
  final List<BoxShadow> shadow;

  @override
  Widget build(BuildContext context) {
    final t = snapshot.track;
    final cover = size * coverFraction;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: RingPainter(progress: progressOf(snapshot), radius: size * radiusFraction, stroke: stroke),
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: shadow),
            child: CoverArt(
              image: t == null ? null : coverImageFor(t),
              cover: coverPaintFor(t),
              size: cover,
            ),
          ),
        ),
      ),
    );
  }
}

/// Seek by touching the progress ring: drag round it (or tap a point on it).
/// Only a band around the ring takes touches, so the cover's middle and the
/// rest of the page keep their own gestures. Reports 0..1 from 12 o'clock.
///
/// Feel: a drag begins with [SereneHaptics.dragStart], then a tick at every
/// whole 10 s of the song it crosses (when [durationMs] is given); a tap-seek
/// gives one tick. While dragged, [drag] is true so [SmoothRing] thickens.
class RingSeek extends StatefulWidget {
  const RingSeek({super.key, required this.radius, required this.band, required this.onChanged, required this.onEnd, this.enabled = true, this.durationMs, this.drag});

  /// Ring radius inside this box (the box is square, ring centred).
  final double radius;

  /// How far inside/outside the ring a touch still counts.
  final (double inner, double outer) band;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onEnd;
  final bool enabled;

  /// Song length, for the tick felt at every whole 10 s mark. Null: no ticks.
  final int? durationMs;

  /// Set true while the ring is being dragged, false on release.
  final ValueNotifier<bool>? drag;

  @override
  State<RingSeek> createState() => _RingSeekState();
}

/// Which whole 10-second mark [p] (0..1) of a [durationMs] song is at.
int tenSecondMark(double p, int durationMs) => (p * durationMs / 10000).floor();

class _RingSeekState extends State<RingSeek> {
  double? _last;
  bool _dragged = false;
  int? _mark;

  double _at(Offset local, Size size) {
    final v = local - size.center(Offset.zero);
    var p = (math.atan2(v.dx, -v.dy) / (2 * math.pi)) % 1.0;
    // Don't wrap round 12 o'clock mid-drag: stick to the end you came from.
    final last = _last;
    if (last != null && (p - last).abs() > 0.5) p = last > 0.5 ? 1.0 : 0.0;
    return _last = p;
  }

  void _release() => widget.drag?.value = false;

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return const SizedBox.expand();
    return LayoutBuilder(builder: (context, c) {
      final size = c.biggest;
      void move(Offset o) {
        final p = _at(o, size);
        final d = widget.durationMs;
        if (d != null) {
          final m = tenSecondMark(p, d);
          if (_dragged && _mark != null && m != _mark) SereneHaptics.tick();
          _mark = m;
        }
        widget.onChanged(p);
      }

      void dragStart(Offset o) {
        _dragged = true;
        _mark = null; // the first mark is where we start, not a crossing
        widget.drag?.value = true;
        SereneHaptics.dragStart();
        move(o);
      }

      void end() {
        final p = _last;
        _last = null;
        if (p != null) {
          if (!_dragged) SereneHaptics.tick(); // a tap-seek
          widget.onEnd(p);
        }
        _dragged = false;
        _release();
      }

      void cancel() {
        _last = null;
        _dragged = false;
        _release();
      }

      return _AnnulusHit(
        radius: widget.radius,
        band: widget.band,
        child: Semantics(
          slider: true,
          label: 'Seek',
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (d) => move(d.localPosition),
            onTapUp: (_) => end(),
            onTapCancel: () => _last = null,
            // Vertical and horizontal drags (not pan: Flutter ignores pan when
            // both exist). The vertical one must win against the page's
            // swipe-down.
            onVerticalDragStart: (d) => dragStart(d.localPosition),
            onVerticalDragUpdate: (d) => move(d.localPosition),
            onVerticalDragEnd: (_) => end(),
            onVerticalDragCancel: cancel,
            onHorizontalDragStart: (d) => dragStart(d.localPosition),
            onHorizontalDragUpdate: (d) => move(d.localPosition),
            onHorizontalDragEnd: (_) => end(),
            onHorizontalDragCancel: cancel,
            child: const SizedBox.expand(),
          ),
        ),
      );
    });
  }
}

class _AnnulusHit extends SingleChildRenderObjectWidget {
  const _AnnulusHit({required this.radius, required this.band, super.child});
  final double radius;
  final (double, double) band;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderAnnulusHit(radius, band);
  @override
  void updateRenderObject(BuildContext context, _RenderAnnulusHit r) => r
    ..radius = radius
    ..band = band;
}

class _RenderAnnulusHit extends RenderProxyBox {
  _RenderAnnulusHit(this.radius, this.band);
  double radius;
  (double, double) band;
  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final d = (position - size.center(Offset.zero)).distance;
    if (d < radius - band.$1 || d > radius + band.$2) return false;
    return super.hitTest(result, position: position);
  }
}

// ------------------------------------------------------- cover flight sizes

/// Logical size of the big Now Playing cover (open.html, 760 px).
final double nowPlayingCoverLogical = dp(760);

/// Logical size of the mini player's cover: exactly what the design MiniPlayer
/// passes to its CoverArt (`SereneSizes.miniCover`, 52 real dp, in layout units),
/// so the decode key matches and the flight's fallback picture is already cached.
double miniCoverLogicalOf(BuildContext context) => SereneFit.realDp(context, SereneSizes.miniCover);

/// The one place that decides how a cover is decoded at a logical size. The
/// mini player, Now Playing and the pre-load all go through here, so the
/// image cache key is the same on every side.
ImageProvider coverDecodeAt(ImageProvider image, double logicalSize, double devicePixelRatio) =>
    ResizeImage.resizeIfNeeded((logicalSize * devicePixelRatio).round(), null, image);

/// Starts decoding a track's cover at the big Now Playing size, so the cover
/// flight finds it ready. Safe to call often (the image cache dedups) and
/// never throws.
void precacheNowPlayingCover(BuildContext context, Track? t) {
  if (t == null) return;
  final image = coverImageFor(t);
  if (image == null) return;
  final dpr = MediaQuery.devicePixelRatioOf(context);
  precacheImage(coverDecodeAt(image, nowPlayingCoverLogical, dpr), context, onError: (_, _) {}).catchError((_) {});
}

/// The Now Playing cover. It is always built at [nowPlayingCoverLogical] and
/// scaled to whatever box it is given, so the decode never changes while the
/// cover flies or shrinks. Until the big decode is ready, the mini player's
/// already-cached picture is shown, scaled up, instead of a bare disc.
///
/// It looks like the design [CoverArt]: a flat disc in the cover's own colour
/// while the picture loads (never a grey flash or a painted fake), a hairline
/// ring, a colour disc with the title's first letter when there is no art, and
/// with [shadow] the two-layer tinted cover shadow ([paused] softens it).
/// Use [FlightCover.forTrack] to build it from a song.
class FlightCover extends StatelessWidget {
  const FlightCover({super.key, required this.image, this.cover, this.title, this.shadow = false, this.paused = false, this.fallbackCover});

  /// The cover for [t]: its artwork, the painted preset for `cover://` demo
  /// covers, or a letter disc from the title when it has no art at all.
  factory FlightCover.forTrack(Track? t, {Key? key, bool shadow = false, bool paused = false}) => FlightCover(
        key: key,
        image: t == null ? null : coverImageFor(t),
        cover: t != null && demoCoverName(t) != null ? coverPaintFor(t) : null,
        title: t?.title,
        shadow: shadow,
        paused: paused,
        fallbackCover: t == null ? null : coverPaintFor(t),
      );

  final ImageProvider? image;

  /// A painted preset cover (demo covers). Null with no image: a letter disc.
  final SereneCover? cover;

  /// What shows when the picture cannot be loaded at all (a bad address, a broken file):
  /// the same painted cover the mini player falls back to, else the letter disc.
  final SereneCover? fallbackCover;
  final String? title;
  final bool shadow;
  final bool paused;

  @override
  Widget build(BuildContext context) {
    final big = nowPlayingCoverLogical;
    final img = image;
    final Widget art;
    Color? tint;
    if (img == null) {
      art = CoverArt(cover: cover, title: title, size: big, shadow: shadow, paused: paused);
    } else {
      final dpr = MediaQuery.devicePixelRatioOf(context);
      final reduced = SereneMotion.reduced(context);
      tint = sereneCoverColorsCached(img)?.tint;
      Widget decoded(ImageProvider p, {bool fade = false}) => Image(
            image: p,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => fade ? CoverArt(cover: fallbackCover, title: title, size: big) : const SizedBox.shrink(),
            frameBuilder: (context, child, frame, sync) {
              if (sync) return child;
              if (!fade) return frame == null ? const SizedBox.shrink() : child;
              return AnimatedOpacity(opacity: frame == null ? 0 : 1, duration: reduced ? SereneMotion.fast : SereneMotion.short, curve: SereneMotion.enter, child: child);
            },
          );
      Widget disc = ClipOval(
        child: SizedBox.square(
          dimension: big,
          child: Stack(fit: StackFit.expand, children: [
            ColoredBox(color: tint ?? SereneColors.surface2),
            decoded(coverDecodeAt(img, miniCoverLogicalOf(context), dpr)),
            decoded(coverDecodeAt(img, big, dpr), fade: true),
            // The hairline ring, as on every CoverArt.
            const DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.fromBorderSide(BorderSide(color: SereneColors.fill))),
            ),
          ]),
        ),
      );
      if (shadow) disc = DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: coverShadows(tint, paused: paused)), child: disc);
      art = disc;
    }
    return FittedBox(child: RepaintBoundary(child: art));
  }
}

// ------------------------------------------------------------ playing from

/// What the "Playing from ..." line says: the real kind of the source, then its name, so a
/// playlist named "Song ANIME and Random" never reads like a song. Null when nothing is
/// known (the page then says "Now playing").
///
/// The kind comes from [PlayContext.contextType]; the core's `other` carries no kind (it is
/// used for mood mixes, "On this day" and the like), so those show the bare name. A `search`
/// context is either a tapped search result (the title already starts "Search: ") or an
/// online playlist opened from a search, which is named as a playlist.
String? playingFromLabel(PlayContext? c) {
  if (c == null) return null;
  final name = c.title?.trim() ?? '';
  switch (c.contextType) {
    case ContextType.liked:
      return 'Playing from Liked songs';
    case ContextType.search:
      if (name.isEmpty) return 'Playing from search';
      if (name.toLowerCase().startsWith('search:')) return 'Playing from search: ${name.substring(7).trim()}';
      return 'Playing from playlist · $name';
    case ContextType.album:
      return _from('album', name);
    case ContextType.playlist:
      return _from('playlist', name);
    case ContextType.artist:
      return _from('artist', name);
    case ContextType.mix:
      return _from('mix', name);
    case ContextType.radio:
      return _from('radio', name);
    case ContextType.local:
      return name.isEmpty ? 'Playing from this phone' : 'Playing from folder · $name';
    case ContextType.other:
      return name.isEmpty ? null : 'Playing from $name';
  }
}

String _from(String kind, String name) => name.isEmpty ? 'Playing from $kind' : 'Playing from $kind · $name';

// ------------------------------------------------------------- up next peek

/// How long before the end of a song the "Up next" peek shows.
const upNextWindow = Duration(seconds: 20); // when to show the peek: a time before the end, not motion

/// A small pill, "Up next · title · artist", that fades in over the last 20 s
/// of a song when there is a next song and repeat-one is off. [show] is the
/// page's own say (cover view, no flight, no ring seek). It listens to the
/// player itself, so only a change of "inside the last 20 s" rebuilds it.
class UpNextPeek extends ConsumerStatefulWidget {
  const UpNextPeek({super.key, required this.show, required this.onTap});
  final bool show;
  final VoidCallback onTap;

  /// The clear space (real dp) between the chip row and the pill below it.
  static const double gapBelowChips = 12;

  /// How tall the pill is (layout dp): the compact cover plus its padding, or the one line
  /// of text at the phone's text size if that is taller. Used to see if there is room for it.
  static double heightOf(BuildContext context) {
    final cover = SereneFit.realDp(context, SereneSizes.upNextCover);
    final fs = SereneType.meta.fontSize ?? 14;
    final line = MediaQuery.textScalerOf(context).scale(fs) * (SereneType.meta.height ?? 1.4);
    return (cover > line ? cover : line) + dp(8);
  }

  @override
  ConsumerState<UpNextPeek> createState() => _UpNextPeekState();
}

class _UpNextPeekState extends ConsumerState<UpNextPeek> {
  // Kept while the pill fades out.
  Track? _last;

  @override
  Widget build(BuildContext context) {
    final awake = ref.watch(playerSnapshotProvider.select((a) => (a.value?.playing ?? false) || (a.value?.buffering ?? false)));
    final soon = ref.watch(playerSnapshotProvider.select((a) {
      final s = a.value;
      if (s == null || s.track == null || s.queue?.repeat == RepeatMode.one) return false;
      final d = durationOf(s);
      if (d == null) return false;
      final left = d - s.position;
      return left > Duration.zero && left <= upNextWindow;
    }));
    final next = widget.show && soon ? ref.watch(queueViewProvider).value?.upcoming.firstOrNull?.track : null;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: next == null ? 0 : 1),
      duration: SereneMotion.medium,
      curve: SereneMotion.enter,
      builder: (context, v, _) {
        // Keep showing the last song while the pill fades out.
        final t = next ?? _last;
        if (next != null) _last = next;
        if (v == 0 || t == null) return const SizedBox.shrink();
        return IgnorePointer(
          ignoring: next == null,
          child: Opacity(
            opacity: v,
            child: Semantics(
              button: true,
              label: 'Up next, ${t.title}',
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onTap,
                child: DecoratedBox(
                  decoration: const ShapeDecoration(color: SereneColors.ink7, shape: StadiumBorder()),
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(dp(6), dp(4), dp(28), dp(4)),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      CoverArt(image: coverImageFor(t), cover: coverPaintFor(t), size: SereneFit.realDp(context, SereneSizes.upNextCover)),
                      SizedBox(width: dp(14)),
                      Flexible(
                        child: SereneMarquee('Up next · ${t.title} · ${t.artistDisplay}', active: awake, style: SereneType.meta),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}


// ------------------------------------------------------------ mode toggle

/// The shuffle / repeat look (#123), shared by Now Playing and the queue page.
/// Off: ink2 glyph. On: amber glyph with a small amber dot under it. Repeat
/// instead sets [insideNumber] true: no dot, and [inside] ("1", or the count)
/// is drawn in the middle of the loop, popping in over [SereneMotion.short] on
/// [SereneMotion.enter]. [glyphScale] draws the glyph larger inside the same
/// button (the button never changes size). The colour fades the same way; with
/// "remove animations" on it changes at once. Vibrates ([SereneHaptics.toggle])
/// on the user's tap only. [size] is the glyph size (default 56 mockup px); the
/// touch target is at least 48 real dp.
class ModeToggle extends StatelessWidget {
  const ModeToggle({
    super.key,
    required this.icon,
    required this.on,
    required this.onTap,
    required this.semanticLabel,
    this.inside,
    this.insideNumber = false,
    this.glyphScale = 1,
    this.size,
  });
  final Object icon;
  final bool on;
  final String? inside;
  final bool insideNumber;
  final double glyphScale;
  final VoidCallback? onTap;
  final String semanticLabel;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final base = size ?? dp(56);
    // The button is sized from the base glyph, so a larger drawn glyph never changes it.
    final target = math.max(base + dp(40), SereneFit.realDp(context, SereneSizes.iconButton));
    final glyph = base * glyphScale;
    final d = SereneMotion.reduced(context) ? Duration.zero : SereneMotion.short;
    final dot = dp(10);
    final text = inside;
    return SerenePressable(
      shape: const CircleBorder(),
      semanticLabel: semanticLabel,
      haptic: SereneHaptics.toggle,
      onTap: onTap,
      width: target,
      height: target,
      alignment: Alignment.center,
      child: Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
        TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: on ? SereneColors.amber : SereneColors.ink2),
          duration: d,
          curve: SereneMotion.enter,
          builder: (_, c, _) => PIcon(icon, size: glyph, color: c ?? SereneColors.ink2),
        ),
        if (!insideNumber)
          Positioned(
            bottom: (target - glyph) / 2 - dot - dp(4),
            child: AnimatedScale(
              scale: on ? 1 : 0,
              duration: d,
              curve: SereneMotion.enter,
              child: Container(key: const ValueKey('mode-dot'), width: dot, height: dot, decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amber)),
            ),
          ),
        if (insideNumber && text != null)
          // Tabular bold amber, small enough to sit in the loop without touching the arrows.
          Transform.translate(
            offset: Offset(0, -glyph * 0.045), // the loop's middle sits a touch above the box middle
            child: AnimatedScale(
              scale: on ? 1 : 0,
              duration: d,
              curve: SereneMotion.enter,
              child: Text(
                text,
                key: const ValueKey('mode-inside'),
                style: SereneType.caption.copyWith(color: SereneColors.amber, fontWeight: FontWeight.w700, fontSize: glyph * (text.length > 1 ? 0.24 : 0.3), height: 1).tabular,
              ),
            ),
        ),
      ]),
    );
  }
}
