/// Now Playing, laid out from the concept video (`open.html` for the cover
/// view, `finale.html` for the lyrics view). Every number is a mockup pixel
/// on the 1080 × 1920 phone, turned into Flutter units with `dp()`.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart' show PointerDeviceKind, VelocityTracker;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/physics.dart' show SpringSimulation;
import 'package:flutter/rendering.dart' show BoxHitTestResult, RenderProxyBox;
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show LrcLine, LyricWord, Lyrics, RepeatMode, Track;
import 'package:serene_music/core/player/player_providers.dart' show playerSnapshotProvider;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/state/library_changes_provider.dart' show likesChangedProvider;
import 'package:serene_music/core/state/queue_providers.dart';
import 'package:serene_music/core/state/sleep_timer_provider.dart' show sleepTimerStateProvider;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/nav.dart' show openTrackArtist;

import 'calm_mode.dart';
import 'icons.dart';
import 'lyrics_peek.dart';
import 'lyrics_prefs.dart';
import 'lyrics_words.dart';
import 'menu_sheet.dart';
import 'parts.dart';
import 'covers.dart' show coverColorsFor, coverLookReadyProvider;
import 'playing_backend.dart';
import 'queue_sheet.dart';
import 'sleep_sheet.dart' show SleepSheet, sleepControlProvider, sleepCountdownProvider;
import 'package:serene_music/design/theme/theme_art.dart';

// ---------------------------------------------------------------- routes

/// Opens the full-screen Now Playing page. From the mini player the pill
/// grows into the page and the cover flies; otherwise it rises.
Future<void> openNowPlaying(BuildContext context) => openNowPlayingFrom(context);

Future<void> openNowPlayingFrom(BuildContext context, {Rect? pill, Rect? cover}) =>
    Navigator.of(context, rootNavigator: true).push<void>(NowPlayingRoute(pill: pill, cover: cover));

/// Mini player → Now Playing: the pill's clip opens to the full screen
/// (0.75 s power2.inOut, `#mini-panel` in the concept video); closing shrinks
/// it back with an ease-in exit.
class NowPlayingRoute extends PageRoute<void> {
  NowPlayingRoute({this.pill, this.cover});
  final Rect? pill;
  final Rect? cover;

  @override
  bool get opaque => false;
  @override
  Color? get barrierColor => null;
  @override
  String? get barrierLabel => null;
  @override
  bool get maintainState => true;
  @override
  Duration get transitionDuration => SereneMotion.arriveLong;
  @override
  Duration get reverseTransitionDuration => SereneMotion.long;

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      Material(type: MaterialType.transparency, child: NowPlayingPage(coverFrom: cover));

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final from = pill;
    if (from == null) {
      return SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero)
            .animate(CurvedAnimation(parent: animation, curve: SereneMotion.expoOut, reverseCurve: SereneMotion.leave)),
        child: child,
      );
    }
    final a = CurvedAnimation(parent: animation, curve: SereneMotion.power2InOut, reverseCurve: SereneMotion.leave);
    return AnimatedBuilder(
      animation: a,
      child: child,
      builder: (context, child) {
        if (a.value >= 1) return child!;
        final full = Offset.zero & MediaQuery.sizeOf(context);
        return ClipRRect(
          clipper: _RectClip(Rect.lerp(from, full, a.value)!, ui.lerpDouble(from.height / 2, 0, a.value)!),
          child: child,
        );
      },
    );
  }
}

class _RectClip extends CustomClipper<RRect> {
  _RectClip(this.rect, this.radius);
  final Rect rect;
  final double radius;
  @override
  RRect getClip(Size size) => RRect.fromRectAndRadius(rect, Radius.circular(radius));
  @override
  bool shouldReclip(_RectClip old) => old.rect != rect || old.radius != radius;
}

/// Pushes a quiet full-screen page (car, alarm) with a fade.
Future<void> pushFade(BuildContext context, Widget page) =>
    Navigator.of(context).push<void>(PageRouteBuilder<void>(
      settings: RouteSettings(name: '${page.runtimeType}'),
      pageBuilder: (_, _, _) => Material(type: MaterialType.transparency, child: page),
      transitionDuration: SereneMotion.arriveShort,
      reverseTransitionDuration: SereneMotion.exit,
      transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
    ));

// ---------------------------------------------------------------- frame

/// Mockup frame: x/y in mockup px from the top-left of the 1080-wide phone.
/// Taller phones get the extra height shared out below the header.
class _Frame {
  _Frame(this.size) : extra = math.max(0, size.height / dp(1) - 1920);
  final Size size;
  final double extra;

  double x(num px) => dp(px);
  double y(num px, [double share = 0]) => dp(px + extra * share);
}

double _iv(double t, double a, double b, [Curve? c]) {
  final v = ((t - a) / (b - a)).clamp(0.0, 1.0);
  return c == null ? v : c.transform(v);
}


TextStyle _inter(double px, {FontWeight w = FontWeight.w400, Color? color, double ls = 0, double? height}) => TextStyle(
      fontFamily: SereneType.row.fontFamily,
      fontSize: dp(px),
      fontWeight: w,
      color: color ?? SereneColors.ink,
      letterSpacing: dp(px * ls),
      height: height,
    );

/// What to show for an engine error. Raw text ("tcp: ffurl_read returned 0xffffff92") never
/// reaches the screen: network drops read as a retry, anything else as a plain hiccup.
String plainPlaybackError(String raw) {
  final r = raw.toLowerCase();
  const net = ['tcp', 'ffurl', 'connection', 'network', 'timed out', 'timeout', 'socket', 'host', 'dns', 'http', 'ssl', 'tls', 'resolve', 'unreachable', 'reset', 'eof', 'i/o', 'read returned', '0x'];
  if (net.any(r.contains)) return 'Connection dropped, retrying…';
  if (r.contains('not found') || r.contains('no such file') || r.contains('404')) return "Couldn't find this song";
  if (r.contains('decode') || r.contains('format') || r.contains('unsupported')) return "Couldn't play this song";
  return 'Playback hiccup';
}

// ---------------------------------------------------------------- page

/// The player state the page's layout depends on: everything except the song
/// position. The page watches only this, so a position update (several a
/// second) rebuilds just the times, the ring and the lyric line, never the page.
/// The returned snapshot's position is whatever it was at build time, so
/// nothing in the page itself may use it.
PlayerSnapshot _structureOf(WidgetRef ref) {
  ref.watch(playerSnapshotProvider.select((a) {
    final s = a.value ?? const PlayerSnapshot();
    return (s.track, s.queue, s.duration, s.playing, s.buffering, s.lastError);
  }));
  return ref.read(playerSnapshotProvider).value ?? const PlayerSnapshot();
}

class NowPlayingPage extends ConsumerStatefulWidget {
  const NowPlayingPage({super.key, this.coverFrom, this.showLyrics = false});

  /// Global rect of the mini player's cover, for the cover flight.
  final Rect? coverFrom;

  /// Start in the lyrics view.
  final bool showLyrics;

  @override
  ConsumerState<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends ConsumerState<NowPlayingPage> with TickerProviderStateMixin {
  late final _arrive = AnimationController(vsync: this, duration: SereneMotion.arriveLong + SereneMotion.arrive)..forward();
  late final _lyr = AnimationController(vsync: this, duration: SereneMotion.arriveLong, value: widget.showLyrics ? 1 : 0);
  late final _lyrCurve = CurvedAnimation(parent: _lyr, curve: SereneMotion.power2InOut);
  bool _calmOn = false;

  // Pull down to close. One always-present transform follows the finger, so
  // the gesture is never rebuilt out from under it (that used to cancel the
  // first swipe). Released short of closing, it springs back.
  late final _pull = AnimationController.unbounded(vsync: this);
  final _pullVelocity = VelocityTracker.withKind(PointerDeviceKind.touch);
  final _pullClock = Stopwatch()..start();
  bool _closing = false;

  // The ring thickens while a finger is on it (SmoothRing listens).
  final _ringDrag = ValueNotifier<bool>(false);

  // The playback position for the ambience's beat (it reads it each frame).
  final _position = ValueNotifier<Duration>(Duration.zero);

  // The cover's sideways offset: a skip nudge (#122) or a finger drag (#138).
  // Released, it springs back to rest.
  late final _shift = AnimationController.unbounded(vsync: this);
  double _dir = 1; // 1 forward, -1 back: where the next cover comes from (#136)
  String? _lastTrackId;
  String? _warmedNext;
  double _slide = 1; // the direction the cover that just changed came from
  Track? _next; // the song after this one, if the queue has one

  // The slow cover spin (#139): the angle in turns and how fast it goes now (0..1).
  final _angle = ValueNotifier<double>(0);
  late final Ticker _spinTicker = createTicker(_onSpin);
  Duration? _spinLast;
  double _spinSpeed = 0;
  bool _spinWanted = false;
  static const _turnSeconds = 25.0;

  void _onSpin(Duration elapsed) {
    final last = _spinLast;
    _spinLast = elapsed;
    if (last == null) return;
    final dt = (elapsed - last).inMicroseconds / 1e6;
    // Ease towards the target speed over about one medium step.
    final tau = SereneMotion.medium.inMilliseconds / 1000;
    final target = _spinWanted ? 1.0 : 0.0;
    _spinSpeed += (target - _spinSpeed) * (1 - math.exp(-dt / tau));
    if (!_spinWanted && _spinSpeed < 0.002) {
      _spinSpeed = 0;
      _spinTicker.stop();
      _spinLast = null;
      return;
    }
    _angle.value = (_angle.value + _spinSpeed * dt / _turnSeconds) % 1;
  }

  void _setSpin(bool want) {
    if (want == _spinWanted) return;
    _spinWanted = want;
    if (want && !_spinTicker.isActive) {
      _spinLast = null;
      _spinTicker.start();
    }
  }

  /// A little push of the cover towards where the song goes, then a spring back.
  void _nudge(double dir) {
    _dir = dir;
    if (SereneMotion.reduced(context)) return;
    _shift.value = -dp(4) * dir;
    _release();
  }

  void _release([double velocity = 0]) {
    _shift.animateWith(SpringSimulation(SereneMotion.springEffect, _shift.value, 0, velocity));
  }

  void _skip(bool next, {bool nudge = true}) {
    SereneHaptics.confirm();
    if (nudge) {
      _nudge(next ? 1 : -1);
    } else {
      _dir = next ? 1 : -1;
      _release();
    }
    final b = ref.read(playingBackendProvider);
    next ? b.next() : b.previous();
  }

  bool _hasNext = true;

  /// The cover follows the finger. With no next song, going that way pulls
  /// against a rubber band instead.
  void _dragCover(double dx) {
    _shift.stop();
    final rubber = dx < 0 && !_hasNext;
    _shift.value += rubber ? dx * 0.25 : dx;
  }

  void _releaseCover(double velocity) {
    final w = ringWidth * 0.18;
    final goNext = velocity < -300 || (velocity.abs() <= 300 && _shift.value < -w);
    final goBack = velocity > 300 || (velocity.abs() <= 300 && _shift.value > w);
    if (goNext && !_hasNext) {
      SereneHaptics.reject();
      _release();
    } else if (goNext || goBack) {
      _skip(goNext, nudge: false);
    } else {
      _release();
    }
  }

  double ringWidth = 1;

  /// The big cover: it follows a drag or nudge, can turn slowly, eases down a
  /// little when paused, and slides in from the side a new song comes from.
  /// While dragged towards the next song, that song's cover peeks in.
  Widget _movingCover(double w, Track? t, bool playing, bool reduced) {
    ringWidth = w;
    final shift = _shift.value;
    final peek = _next;
    final cover = TweenAnimationBuilder<double>(
      tween: Tween(end: playing ? 1.0 : 0.94),
      duration: reduced ? Duration.zero : SereneMotion.long,
      curve: SereneMotion.enter,
      builder: (context, k, child) => Transform.scale(scale: k, child: child),
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : SereneMotion.long,
        switchInCurve: SereneMotion.enter,
        switchOutCurve: SereneMotion.leave,
        transitionBuilder: (child, anim) {
          final incoming = child.key == ValueKey<String?>(t?.id);
          return AnimatedBuilder(
            animation: anim,
            child: child,
            builder: (context, child) => Opacity(
              opacity: anim.value,
              child: Transform.translate(offset: Offset((1 - anim.value) * dp(60) * (incoming ? _slide : -_slide), 0), child: child),
            ),
          );
        },
        child: SizedBox.expand(key: ValueKey<String?>(t?.id), child: FlightCover.forTrack(t, shadow: true, paused: !playing)),
      ),
    );
    return Stack(clipBehavior: Clip.none, children: [
      if (shift < 0 && peek != null)
        Positioned(
          left: w + dp(24) + shift,
          top: 0,
          width: w,
          height: w,
          child: IgnorePointer(
            child: Opacity(opacity: (-shift / (w * 0.4)).clamp(0.0, 1.0), child: FlightCover.forTrack(peek, shadow: true, paused: false)),
          ),
        ),
      Positioned.fill(
        child: Transform.translate(
          offset: Offset(shift, 0),
          child: Flow(delegate: CoverTurn(_angle), clipBehavior: Clip.none, children: [cover]),
        ),
      ),
    ]);
  }

  // The cover shrinks a little to make room for the lyric preview (#42).
  late final _pv = AnimationController(vsync: this, duration: SereneMotion.arrive);
  late final _pvCurve = CurvedAnimation(parent: _pv, curve: SereneMotion.power2InOut);
  bool _peekWanted = false;

  /// Lyrics timing control shown over the lyrics (#43).
  bool _timing = false;

  // Ring seek: where the finger is (0..1), kept until the player catches up.
  double? _seek;
  bool _seekSent = false;

  /// Lets go of the finger's spot once the player has caught up with it.
  void _settleSeek(PlayerSnapshot s) {
    final want = _seek;
    if (want == null) return;
    if (_seekSent && (progressOf(s) - want).abs() < 0.01) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _seek = null;
            _seekSent = false;
          });
        }
      });
    }
  }

  Future<void> _seekTo(PlayerSnapshot s, double p) async {
    final total = durationOf(s);
    if (total == null) {
      setState(() => _seek = null);
      return;
    }
    setState(() => _seekSent = true);
    // Let go of the shown position even if the player never reports back, or refused.
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted && _seekSent) {
        setState(() {
          _seek = null;
          _seekSent = false;
        });
      }
    });
    try {
      await ref.read(playingBackendProvider).seek(total * p);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't move in the song.");
    }
  }

  @override
  void initState() {
    super.initState();
    // A like or unlike from anywhere (the notification, say) refreshes the heart.
    ref.listenManual(playerSnapshotProvider, (_, n) {
      final v = n.value;
      if (v != null) _position.value = v.position;
    }, fireImmediately: true);
    ref.listenManual(likesChangedProvider, (_, _) {
      final t = ref.read(playerSnapshotProvider).value?.track;
      if (t != null) ref.invalidate(trackLikedProvider(t.id));
    });
  }

  void _setPeek(bool want) {
    if (want == _peekWanted) return;
    _peekWanted = want;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
        _pv.value = want ? 1 : 0;
      } else {
        _pv.animateTo(want ? 1 : 0);
      }
    });
  }

  /// The big cover's rectangle: smaller while the lyric preview is shown.
  Rect _bigRect(_Frame f) {
    final k = _pvCurve.value;
    final size = 760 - 80 * k;
    return Rect.fromLTWH(f.x(160 + 40 * k), f.y(320, 0.3), f.x(size), f.x(size));
  }

  @override
  void dispose() {
    _spinTicker.dispose();
    _angle.dispose();
    _shift.dispose();
    _pull.dispose();
    _position.dispose();
    _ringDrag.dispose();
    _pvCurve.dispose();
    _pv.dispose();
    _lyrCurve.dispose();
    _arrive.dispose();
    _lyr.dispose();
    super.dispose();
  }

  void _openLyricsView() => _lyr.forward();

  /// The finger pulls the page down by [dy].
  void _pullBy(double dy) {
    if (_closing) return;
    _pull.stop();
    _pull.value = math.max(0, _pull.value + dy);
    _pullVelocity.addPosition(_pullClock.elapsed, Offset(0, _pull.value));
  }

  /// The finger lifted at [velocity] (dp/s, down is positive): close when it
  /// went far enough or fast enough, else spring back.
  void _pullEnd(double velocity, double height) {
    if (_closing || _pull.value <= 0) return;
    if (_pull.value > height * 0.22 || velocity > 700) {
      _closing = true;
      Navigator.of(context).maybePop().then((popped) {
        _closing = false;
        if (!popped && mounted) _pullBack();
      });
    } else {
      _pullBack(velocity);
    }
  }

  void _pullBack([double velocity = 0]) {
    if (SereneMotion.reduced(context)) {
      _pull.value = 0;
      return;
    }
    _pull.animateWith(SpringSimulation(SereneMotion.springMove, _pull.value, 0, velocity));
  }

  /// End of a pull that came from a child (the lyrics at their top).
  void _pullEndTracked(double height) => _pullEnd(_pullVelocity.getVelocity().pixelsPerSecond.dy, height);

  void _toggleLyrics() => _lyr.status == AnimationStatus.forward || _lyr.value == 1 ? _lyr.reverse() : _lyr.forward();

  Future<void> _openCalm(Offset origin, double startRadius) async {
    setState(() => _calmOn = true);
    await Future<void>.delayed(SereneMotion.short);
    if (!mounted) return;
    await openCalm(context, origin: origin, startRadius: startRadius);
    if (mounted) setState(() => _calmOn = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = _structureOf(ref);
    final t = s.track;
    final hasPeek = t != null && ref.watch(lyricsPeekAvailableProvider(t.id));
    _setPeek(hasPeek);
    _setSpin(ref.watch(coverSpinProvider) && s.playing && !SereneMotion.reduced(context));
    if (t?.id != _lastTrackId) {
      _lastTrackId = t?.id;
      _slide = _dir;
      _dir = 1;
    }
    // The next song's colours and cover are read before it starts (#137).
    final next = ref.watch(queueViewProvider).value?.upcoming.firstOrNull?.track;
    if (next != null && next.id != _warmedNext) {
      _warmedNext = next.id;
      lookFor(next);
      final img = coverImageFor(next);
      if (img != null) sereneCoverColors(img);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) precacheNowPlayingCover(context, next);
      });
    }
    _next = next;
    _hasNext = next != null || (s.queue?.repeat ?? RepeatMode.off) != RepeatMode.off;
    final route = ModalRoute.of(context);
    final routeAnim = route?.animation ?? kAlwaysCompleteAnimation;
    return LayoutBuilder(builder: (context, c) {
      final f = _Frame(c.biggest);
      Widget page = AnimatedBuilder(
        animation: Listenable.merge([_arrive, _lyrCurve, _pvCurve, routeAnim]),
        builder: (context, _) => _build(context, f, s, t, routeAnim),
      );
      // A pull anywhere on the page closes it in one go. The transform below is
      // always there (offset zero at rest), so the gesture is never replaced.
      final height = f.size.height < dp(1920) ? dp(1920) : c.maxHeight;
      page = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: (_) => _pullVelocity.addPosition(_pullClock.elapsed, Offset(0, _pull.value)),
        onVerticalDragUpdate: (d) => _pullBy(d.delta.dy),
        onVerticalDragEnd: (d) => _pullEnd(d.primaryVelocity ?? 0, height),
        onVerticalDragCancel: () => _pullEnd(0, height),
        child: page,
      );
      page = AnimatedBuilder(
        animation: _pull,
        child: page,
        builder: (context, child) => Transform.translate(offset: Offset(0, math.max(0, _pull.value)), child: child),
      );
      if (f.size.height < dp(1920)) {
        // Short screens: fit the whole 1080 × 1920 frame.
        return FittedBox(child: SizedBox(width: c.maxWidth, height: dp(1920), child: page));
      }
      return page;
    });
  }

  Widget _build(BuildContext context, _Frame f, PlayerSnapshot s, Track? t, Animation<double> routeAnim) {
    final L = _lyrCurve.value; // 0 cover view → 1 lyrics view
    final a = _arrive.value;
    final r = routeAnim.value;
    final flying = widget.coverFrom != null && routeAnim.status != AnimationStatus.completed && r < 1;
    ref.watch(coverLookReadyProvider);
    final look = lookFor(t);
    final queue = s.queue;

    // Cover rect: big (open.html) → small (finale.html header).
    final big = _bigRect(f);
    final small = Rect.fromLTWH(f.x(80), f.y(200), f.x(120), f.x(120));
    var coverRect = Rect.lerp(big, small, L)!;
    if (flying) {
      final k = (routeAnim.status == AnimationStatus.reverse ? SereneMotion.leave : SereneMotion.power2InOut).transform(r);
      coverRect = Rect.lerp(widget.coverFrom, coverRect, k)!;
    }
    final ringBox = coverRect.inflate(coverRect.width * 42 / 760);
    final ringOpacity = _iv(a, 0.2, 0.6) * (1 - _iv(L, 0, 0.45)) * (flying ? _iv(r, 0.7, 1) : 1);
    final ringScale = 0.94 + 0.06 * _iv(a, 0.2, 0.75, SereneMotion.expoOut);
    final pv = _pvCurve.value;
    final lyr = t == null ? null : ref.watch(lyricsProvider(t.id)).value;
    final hasSynced = lyr != null && !lyr.instrumental && lyr.synced.isNotEmpty;
    final blurCover = (t != null && ref.watch(lyricsBlurCoverProvider)) ? coverImageFor(t) : null;
    final playing = s.playing;
    final reduced = SereneMotion.reduced(context);

    final coverView = 1 - _iv(L, 0, 0.45);
    final lyricView = _iv(L, 0.45, 1);
    final ctlTop = ui.lerpDouble(f.y(1400, 0.55), f.y(1530, 0.55), L)!;
    final chipTop = ui.lerpDouble(f.y(1630, 0.55), f.y(1771, 0.55), L)!;

    return TweenAnimationBuilder<CoverLook>(
      tween: _LookTween(end: look),
      duration: SereneMotion.colour,
      curve: SereneMotion.power2InOut,
      builder: (context, lk, _) => Stack(clipBehavior: Clip.none, children: [
        // Background: the mini player's colour, then the cover tint fade.
        Positioned.fill(child: ColoredBox(color: lk.panel)),
        Positioned.fill(
          child: Opacity(
            opacity: widget.coverFrom == null ? 1 : _iv(r, 0.13, 0.93),
            child: DecoratedBox(decoration: BoxDecoration(gradient: lk.npGradient)),
          ),
        ),
        // Gentle movement while the music plays (fix #17): a soft glow of the
        // cover's light drifts slowly behind the cover; it rests when paused.
        Positioned.fill(
          child: IgnorePointer(
            child: Opacity(
              opacity: widget.coverFrom == null ? 1 : _iv(r, 0.13, 0.93),
              child: SereneAmbience(colors: coverColorsFor(ref, t), playing: s.playing, moving: ref.watch(movingBackgroundProvider), bpm: t?.bpm, position: _position),
            ),
          ),
        ),

        // Lyrics over a blurred, darkened copy of the cover (#141): one blur of
        // a small decoded copy, drawn once and kept (no per-frame filter).
        if (lyricView > 0 && blurCover != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: lyricView,
                child: RepaintBoundary(
                  child: Stack(fit: StackFit.expand, children: [
                    ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(sigmaX: dp(36), sigmaY: dp(36), tileMode: TileMode.clamp),
                      child: Image(image: ResizeImage(blurCover, width: 48), fit: BoxFit.cover, filterQuality: FilterQuality.low),
                    ),
                    ColoredBox(color: SereneColors.shadow45),
                  ]),
                ),
              ),
            ),
          ),

        // Header.
        Positioned(
          left: f.x(44),
          top: f.y(92),
          child: SereneHintTarget(id: 'np.close', text: 'Pull down anywhere to close.', child: _Tap(
            label: 'Close',
            size: f.x(96),
            onTap: () => Navigator.of(context).maybePop(),
            child: PIcon(PIcons.chevronDown, size: f.x(56)),
          )),
        ),
        Positioned(
          left: f.x(160),
          width: f.x(760),
          top: f.y(122),
          child: Opacity(
            opacity: _iv(a, 0.1, 0.4),
            child: SereneMarquee(
              playingFromLabel(queue?.context) ?? 'Now playing',
              active: s.playing || s.buffering,
              textAlign: TextAlign.center,
              style: _inter(30, color: SereneColors.ink2),
            ),
          ),
        ),
        if (coverView > 0)
          Positioned(
            left: f.x(942),
            top: f.y(92),
            child: Opacity(
              opacity: coverView,
              child: SereneHintTarget(id: 'np.more', text: 'Bookmarks, sleep timer and more live here.', child: _Tap(
                label: 'More',
                size: f.x(96),
                onTap: t == null ? null : () => showPlayingMenu(context, ref),
                child: PIcon(PIcons.more, size: f.x(56)),
              )),
            ),
          ),

        // Ring + cover.
        Positioned.fromRect(
          rect: ringBox,
          child: Transform.scale(
            scale: ringScale,
            child: Consumer(builder: (context, ref, _) {
              // Only the ring follows each position update.
              final live = snapshotOf(ref);
              _settleSeek(live);
              // Its own layer: a moving ring must not paint the page again.
              return RepaintBoundary(child: SmoothRing(
                snapshot: live,
                radius: ringBox.width * 412 / 844,
                stroke: ringBox.width * 10 / 844,
                opacity: ringOpacity,
                knob: _seek != null && !_seekSent ? ringBox.width * 34 / 844 : 0,
                seek: _seek,
                drag: _ringDrag,
              ));
            }),
          ),
        ),
        Positioned.fromRect(
          rect: coverRect,
          // Its own layer; the turn is only a repaint of a kept picture (see CoverTurn).
          child: RepaintBoundary(
            child: AnimatedBuilder(
              animation: _shift,
              builder: (context, _) => ThemeCoverRing(out: 0.122, playing: playing && coverView > 0.95, child: _movingCover(coverRect.width, t, playing, reduced)),
            ),
          ),
        ),

        // Inside the ring's band: swipe the cover to skip (it follows the
        // finger and the next cover peeks in), long-press for quick actions.
        // The ring band outside it keeps seeking.
        if (coverView > 0.95 && !flying && t != null)
          Positioned.fromRect(
            key: const ValueKey('np-gestures'),
            rect: ringBox,
            child: Center(
              child: SereneHintTarget(id: 'np.cover', text: 'Swipe the cover to change song. Hold it for quick actions.', child: _CoverGestures(
                radius: ringBox.width * 412 / 844 - dp(90),
                onDrag: _dragCover,
                onRelease: _releaseCover,
                onLongPress: () {
                  SereneHaptics.confirm();
                  showCoverQuickActions(context, ref, onLyrics: _openLyricsView);
                },
              )),
            ),
          ),

        // Drag round the ring (or tap it) to seek.
        if (coverView > 0.95 && !flying && t != null)
          Positioned.fromRect(
            key: const ValueKey('np-ring-seek'),
            rect: ringBox,
            child: SereneHintTarget(id: 'np.seek', text: 'Drag around the ring to move through the song.', hitPoint: const Alignment(0, -0.95), child: RingSeek(
              radius: ringBox.width * 412 / 844,
              // Narrower outside the ring while the lyric preview sits just below it.
              band: (dp(90), dp(56 - 32 * pv)),
              drag: _ringDrag,
              onChanged: (p) => setState(() {
                _seek = p;
                _seekSent = false;
              }),
              onEnd: (p) => _seekTo(s, p),
              durationMs: durationOf(s)?.inMilliseconds,
            )),
          ),

        // While the finger is on the ring, the time it points at, big, in the
        // middle of the cover. The sound only jumps when the finger lifts.
        if (coverView > 0.95 && !flying && _seek != null && !_seekSent && durationOf(s) != null)
          Positioned.fromRect(
            key: const ValueKey('np-seek-bubble'),
            rect: coverRect,
            child: IgnorePointer(
              child: Center(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: 1),
                  duration: reduced ? Duration.zero : SereneMotion.short,
                  curve: SereneMotion.enter,
                  builder: (context, k, child) => Opacity(opacity: k, child: child),
                  child: DecoratedBox(
                    decoration: ShapeDecoration(color: SereneColors.shadow45, shape: StadiumBorder()),
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: dp(40), vertical: dp(16)),
                      child: Text(
                        sereneDuration(durationOf(s)! * _seek!),
                        key: const ValueKey('np-seek-time'),
                        style: _inter(150, w: FontWeight.w700).tabular,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Cover view: title, artist, time.
        if (coverView > 0) ..._titleBlock(f, s, t, a, coverView),

        // Lyric preview between the cover and the title (#42).
        if (coverView > 0 && pv > 0 && t != null)
          Positioned(
            left: f.x(80),
            width: f.x(920),
            top: f.y(1040, 0.425),
            child: Opacity(
              opacity: coverView * pv * _iv(a, 0.5, 0.7),
              child: IgnorePointer(
                ignoring: coverView < 0.95 || flying,
                child: LyricsPeek(trackId: t.id, onTap: _openLyricsView),
              ),
            ),
          ),

        // Lyrics view: small header, lines, progress bar.
        if (lyricView > 0) ...[
          Positioned(
            left: f.x(228),
            right: f.x(hasSynced ? 410 : 80),
            top: f.y(214),
            child: Opacity(
              opacity: lyricView,
              child: SereneMarquee(t?.title ?? '', active: s.playing || s.buffering, style: _inter(40, w: FontWeight.w700)),
            ),
          ),
          Positioned(
            left: f.x(228),
            right: f.x(hasSynced ? 410 : 80),
            top: f.y(266),
            child: Opacity(
              opacity: lyricView,
              child: _artistTap(context, t, SereneMarquee(t?.artistDisplay ?? '', active: s.playing || s.buffering, style: _inter(30, color: SereneColors.ink2))),
            ),
          ),
          if (hasSynced)
            Positioned(
              right: f.x(80),
              top: f.y(206),
              width: f.x(300),
              height: f.x(96),
              child: Opacity(
                opacity: lyricView,
                child: Semantics(
                  button: true,
                  selected: _timing,
                  label: 'Lyrics timing',
                  excludeSemantics: true,
                  child: SereneChip(
                    label: 'Timing',
                    selected: _timing,
                    amber: true,
                    onTap: () {
                      SereneHaptics.toggle();
                      setState(() => _timing = !_timing);
                    },
                  ),
                ),
              ),
            ),
          Positioned(
            left: f.x(80),
            top: f.y(380),
            width: f.x(920),
            height: f.y(950, 0.55) - f.y(0),
            child: _LyricsArea(track: t, reveal: lyricView, onPull: _pullBy, onPullEnd: () => _pullEndTracked(f.size.height < dp(1920) ? dp(1920) : f.size.height)),
          ),
          if (hasSynced && _timing)
            Positioned(
              left: f.x(80),
              width: f.x(920),
              top: f.y(380),
              height: f.y(950, 0.55) - f.y(0),
              child: Align(
                alignment: Alignment.bottomCenter,
                child: Opacity(
                  opacity: lyricView,
                  child: DecoratedBox(
                    decoration: ShapeDecoration(color: SereneColors.surface, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(dp(48)))),
                    child: Padding(padding: EdgeInsets.all(dp(36)), child: LyricsTimingBar(t!.id)),
                  ),
                ),
              ),
            ),
          Positioned(
            left: f.x(80),
            // The bar and both times end above the controls with a gap: the
            // block is 184 px tall and the controls start at 1530.
            top: f.y(1330, 0.55),
            width: f.x(920),
            child: Opacity(opacity: lyricView, child: const _ProgressBar()),
          ),
        ],

        // Up next peek: last 20 s, cover view only. It sits below the chip row with its own
        // gap (never over it), and is left out when the screen has no room for it below.
        Builder(builder: (context) {
          final chipH = SereneFit.realDp(context, SereneSizes.chip);
          // Below the chips' 48 dp touch area, not just their 40 dp look.
          final top = chipTop + SereneFit.realDp(context, SereneSizes.chipTouch) / 2 + chipH / 2 + SereneFit.realDp(context, UpNextPeek.gapBelowChips);
          final frameH = math.max(f.size.height, dp(1920)) - MediaQuery.paddingOf(context).bottom;
          final room = top + UpNextPeek.heightOf(context) <= frameH;
          return Positioned(
            left: f.x(80),
            width: f.x(920),
            top: top,
            child: Center(
              child: UpNextPeek(
                show: room && coverView > 0.95 && !flying && _seek == null && s.lastError == null,
                onTap: () => showQueue(context),
              ),
            ),
          );
        }),

        // Controls: shuffle, previous, play (big), next, repeat.
        Positioned(
          left: f.x(40),
          top: ctlTop,
          width: f.x(1000),
          height: f.x(222),
          child: Opacity(
            opacity: _iv(a, 0.45, 0.75),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.diagonal3Values(0.6 + 0.4 * _iv(a, 0.45, 0.95, SereneMotion.expoOut), 1, 1),
              child: _Controls(snapshot: s, onSkip: _skip),
            ),
          ),
        ),

        // Chips: Lyrics, Calm, heart, Queue.
        ..._chips(f, s, t, a, chipTop, L),

        Positioned(
          left: f.x(80),
          right: f.x(80),
          top: chipTop + f.x(140),
          child: WaitingForNetwork(
            builder: (context, waiting) => waiting
                ? const Center(child: GentleError(waitingForNetworkText))
                : s.lastError != null
                    ? Center(child: GentleError(plainPlaybackError(s.lastError!)))
                    : const SizedBox.shrink(),
          ),
        ),
      ]),
    );
  }

  /// Song changes (#136): the old words fade up and out, the new ones rise in.
  Widget _swap(String? id, Widget child) => AnimatedSwitcher(
        duration: SereneMotion.reduced(context) ? Duration.zero : SereneMotion.medium,
        switchInCurve: SereneMotion.enter,
        switchOutCurve: SereneMotion.leave,
        transitionBuilder: (c, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(anim), child: c),
        ),
        child: KeyedSubtree(key: ValueKey<String?>(id), child: child),
      );

  List<Widget> _titleBlock(_Frame f, PlayerSnapshot s, Track? t, double a, double v) {
    final total = durationOf(s);
    final words = (t?.title ?? 'Nothing playing').split(' ');
    final timeStyle = _inter(34, color: SereneColors.ink2).tabular;
    return [
      Positioned(
        left: f.x(80),
        width: f.x(920),
        top: f.y(1170, 0.55),
        child: Opacity(
          opacity: v,
          child: _swap(t?.id, _TitleText(words: words, t: a, active: s.playing || s.buffering, style: _inter(64, w: FontWeight.w700, ls: -0.02))),
        ),
      ),
      Positioned(
        left: f.x(80),
        width: f.x(920),
        top: f.y(1256, 0.55),
        child: Opacity(
          opacity: v * _iv(a, 0.45, 0.65),
          child: _swap(
            t?.id,
            _artistTap(context, t, SereneMarquee(t?.artistDisplay ?? '', active: s.playing || s.buffering, textAlign: TextAlign.center, style: _inter(36, color: SereneColors.ink2))),
          ),
        ),
      ),
      if (t != null)
        Positioned(
          left: f.x(80),
          width: f.x(920),
          // The row is as tall as the touch area; lifted so the text keeps its place.
          top: f.y(1316, 0.55) - (SereneFit.minTapOf(context) - MediaQuery.textScalerOf(context).scale(dp(34)) * 1.21) / 2,
          child: Opacity(
            opacity: v * _iv(a, 0.5, 0.7),
            child: _TimesRow(total: total, seek: _seek, style: timeStyle),
          ),
        ),
    ];
  }

  List<Widget> _chips(_Frame f, PlayerSnapshot s, Track? t, double a, double top, double L) {
    final liked = t == null ? false : (ref.watch(trackLikedProvider(t.id)).value ?? false);
    final chipH = SereneFit.realDp(context, SereneSizes.chip);
    // The chip looks chipH tall but its tap area is chipTouch: the box grows by half the
    // difference on each side, so the drawn chip stays where it was.
    final touchH = SereneFit.realDp(context, SereneSizes.chipTouch);
    final grow = (touchH - chipH) / 2;
    Widget chip(int i, double left, double width, Widget child, {required String label, VoidCallback? onTap, VoidCallback? onLongPress, Color? bg, GlobalKey? key, bool own = false, Widget Function(Widget)? around}) {
      final k = _iv(a, 0.55 + i * 0.05, 0.9 + i * 0.05, SereneMotion.expoOut);
      return Positioned(
        left: f.x(left),
        top: top - grow,
        width: f.x(width),
        child: (around ?? (w) => w)(Opacity(
          opacity: _iv(a, 0.55 + i * 0.05, 0.75 + i * 0.05),
          child: Transform.scale(
            scale: 0.8 + 0.2 * k,
            child: own
                ? GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onTap,
                    child: SizedBox(
                      height: touchH,
                      child: Center(
                        child: SizedBox(height: chipH, child: DecoratedBox(decoration: ShapeDecoration(color: bg ?? SereneColors.fill, shape: const StadiumBorder()), child: Center(child: child))),
                      ),
                    ),
                  )
                : SerenePressable(
                    key: key,
                    semanticLabel: label,
                    color: bg ?? SereneColors.fill,
                    pressedColor: SereneColors.ink20,
                    onTap: onTap,
                    onLongPress: onLongPress,
                    height: chipH,
                    touchMinHeight: touchH,
                    alignment: Alignment.center,
                    child: Padding(padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 6)), child: child),
                  ),
          ),
        )),
      );
    }

    final iconSize = SereneFit.realDp(context, SereneSizes.chipIcon);
    // With a sleep timer running there are five chips, so they get narrower.
    final sleepSongs = ref.watch(sleepSongsProvider);
    final sl = sleepSongs != null || ref.watch(sleepTimerStateProvider).active;
    // The label is one line that shrinks to fit (down to 70%); with five chips there is no
    // room for an icon as well, so the words alone show. The chip keeps its size.
    Widget label(Object svg, String text, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
          if (!sl) ...[PIcon(svg, size: iconSize, color: color), SizedBox(width: dp(14))],
          Flexible(child: SereneFitLabel(text, style: _inter(34, color: color), textAlign: TextAlign.start)),
        ]);
    final lyricsColor = Color.lerp(SereneColors.ink80, SereneColors.ink, L)!;
    final calmKey = GlobalKey();
    return [
      chip(0, sl ? 65 : 109, sl ? 170 : 220, label(PIcons.lyrics, 'Lyrics', lyricsColor),
          label: L > 0.5 ? 'Hide lyrics' : 'Lyrics', bg: Color.lerp(SereneColors.fill, SereneColors.ink20, L)!, onTap: t == null ? null : _toggleLyrics,
          around: (w) => SereneHintTarget(id: 'np.lyrics', text: 'Lyrics. Tap any line to jump there.', child: w)),
      chip(
        1,
        sl ? 255 : 356,
        sl ? 160 : 210,
        TweenAnimationBuilder<double>(
          tween: Tween(end: _calmOn ? 1 : 0),
          duration: SereneMotion.short,
          curve: SereneMotion.expoOut,
          builder: (_, k, _) => label(PIcons.calm, 'Calm', Color.lerp(SereneColors.ink80, SereneColors.ground, k)!),
        ),
        label: 'Calm mode',
        bg: _calmOn ? SereneColors.on : SereneColors.fill,
        key: calmKey,
        onTap: t == null
            ? null
            : () {
                // The colours flood out of the cover.
                final box = context.findRenderObject() as RenderBox?;
                final big = _bigRect(f);
                final small = Rect.fromLTWH(f.x(80), f.y(200), f.x(120), f.x(120));
                final cover = Rect.lerp(big, small, L)!;
                final origin = box == null ? cover.center : box.localToGlobal(cover.center);
                _openCalm(origin, L > 0.5 ? 0 : cover.width / 2);
              },
      ),
      chip(
        2,
        sl ? 435 : 593,
        130,
        SereneHeartButton(
          liked: liked,
          size: iconSize + dp(6),
          onChanged: t == null ? null : (_) => toggleLike(ref, t.id, liked),
        ),
        label: liked ? 'Unlike' : 'Like',
        onTap: t == null ? null : () => toggleLike(ref, t.id, liked),
        own: true,
      ),
      if (sl)
        chip(
          4,
          585,
          240,
          const _SleepChipLabel(),
          label: 'Sleep timer',
          bg: SereneColors.onSoft,
          onTap: () => showSereneSheet<void>(context, builder: (_) => const SleepSheet()),
          // Five more minutes, when it counts minutes; songs are counted by themselves.
          onLongPress: ref.watch(sleepTimerStateProvider).remaining == null
              ? null
              : () {
                  SereneHaptics.confirm();
                  ref.read(sleepControlProvider).plusFive();
                },
        ),
      chip(3, sl ? 845 : 750, sl ? 170 : 220, label(PIcons.queue, 'Queue', SereneColors.ink80), label: 'Queue', onTap: () => showQueue(context)),
    ];
  }
}

/// The song's title: its words land one after another on arrival, then it is
/// one line that scrolls if it is too long to fit.
class _TitleText extends StatelessWidget {
  const _TitleText({required this.words, required this.t, required this.active, required this.style});
  final List<String> words;
  final double t;
  final bool active;
  final TextStyle style;

  @override
  Widget build(BuildContext context) =>
      t >= 1 ? SereneMarquee(words.join(' '), active: active, textAlign: TextAlign.center, style: style) : _ArrivingWords(words: words, t: t, active: active, style: style);
}

/// "1:16 / 4:12" under the title. Only this row follows each position update.
/// One even line: the same gap either side of the slash. The end time's 48 dp touch area
/// reaches out invisibly ([_HitSlop]) instead of adding space.
class _TimesRow extends ConsumerWidget {
  const _TimesRow({required this.total, required this.seek, required this.style});
  final Duration? total;
  final double? seek;
  final TextStyle style;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pos = ref.watch(playerSnapshotProvider.select((a) => a.value?.position ?? Duration.zero));
    final total = this.total;
    final shown = seek == null || total == null ? pos : total * seek!;
    final pad = _EndTime.sidePad(context);
    return SizedBox(
      height: SereneFit.minTapOf(context),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.center, children: [
        Padding(padding: EdgeInsets.symmetric(horizontal: pad), child: Text(sereneDuration(shown), key: const ValueKey('np-time-pos'), style: style)),
        Text('/', key: const ValueKey('np-time-slash'), style: style),
        _EndTime(total: total, shown: shown, style: style),
      ]),
    );
  }
}

/// The end time. Tap it to show what is left ("−2:14") instead of the length;
/// the choice is remembered on this phone.
class _EndTime extends ConsumerWidget {
  const _EndTime({required this.total, required this.shown, required this.style});
  final Duration? total;
  final Duration shown;
  final TextStyle style;

  /// The small room either side of the time text (the pressed look's edge); the position
  /// beside the slash gets the same, so the two gaps match.
  static double sidePad(BuildContext context) => SereneFit.realDp(context, 5);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final left = ref.watch(npTimeLeftProvider);
    final total = this.total;
    final text = total == null ? '--:--' : (left ? '−${sereneDuration(total > shown ? total - shown : Duration.zero)}' : sereneDuration(total));
    final tap = SereneFit.minTapOf(context);
    // The slop is the outermost box: every box above it would turn away a touch that lands outside its size.
    return _HitSlop(
      minSize: Size(tap, tap),
      child: Opacity(
        opacity: total == null ? 0.4 : 1,
        child: SerenePressable(
          key: const ValueKey('np-time-end'),
          semanticLabel: text,
          pressedColor: SereneColors.fill,
          onTap: total == null ? null : () => ref.read(npTimeLeftProvider.notifier).set(!left),
          padding: EdgeInsets.symmetric(horizontal: sidePad(context), vertical: SereneFit.realDp(context, 4)),
          child: Text(text, maxLines: 1, softWrap: false, style: style.tabular),
        ),
      ),
    );
  }
}

/// Lays out its child at its own size but answers touches in an area of at least
/// [minSize] around it, so a small label can have a 48 dp touch target without taking up
/// that space. A touch in the extra area reaches the child as if it landed on its edge.
class _HitSlop extends SingleChildRenderObjectWidget {
  const _HitSlop({required this.minSize, required super.child});
  final Size minSize;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitSlop(minSize);

  @override
  void updateRenderObject(BuildContext context, _RenderHitSlop renderObject) => renderObject.minSize = minSize;
}

class _RenderHitSlop extends RenderProxyBox {
  _RenderHitSlop(this.minSize);
  Size minSize;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    final dx = math.max(0.0, (minSize.width - size.width) / 2);
    final dy = math.max(0.0, (minSize.height - size.height) / 2);
    if (position.dx < -dx || position.dx > size.width + dx || position.dy < -dy || position.dy > size.height + dy) return false;
    // A box does not contain its far edge, so the touch is moved just inside it.
    return c.hitTest(result, position: Offset(position.dx.clamp(0.0, size.width - 0.01), position.dy.clamp(0.0, size.height - 0.01)));
  }
}

/// The middle of the big cover: swipe left or right to skip, long-press for
/// quick actions. It stops short of the ring's seek band so the two never fight.
class _CoverGestures extends StatelessWidget {
  const _CoverGestures({required this.radius, required this.onDrag, required this.onRelease, required this.onLongPress});
  final double radius;

  /// The finger moved sideways by this much.
  final ValueChanged<double> onDrag;

  /// The finger lifted, with its sideways speed (negative is towards the next song).
  final ValueChanged<double> onRelease;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) => ClipOval(
        child: GestureDetector(
          key: const ValueKey('np-cover-gestures'),
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => SereneHaptics.dragStart(),
          onHorizontalDragUpdate: (d) => onDrag(d.delta.dx),
          onHorizontalDragEnd: (d) => onRelease(d.primaryVelocity ?? 0),
          onHorizontalDragCancel: () => onRelease(0),
          onLongPress: onLongPress,
          child: SizedBox.square(dimension: radius * 2),
        ),
      );
}

/// The sleep timer chip's content: what is left (songs, end of song, or the
/// minutes counting down). Only this widget rebuilds each second.
class _SleepChipLabel extends ConsumerWidget {
  const _SleepChipLabel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final songs = ref.watch(sleepSongsProvider);
    final st = ref.watch(sleepTimerStateProvider);
    final String text;
    if (songs != null) {
      text = '${songs.toGo + 1} songs';
    } else if (st.endOfTrack) {
      text = 'End of song';
    } else {
      text = sereneDuration(ref.watch(sleepCountdownProvider).value?.left ?? st.remaining ?? Duration.zero);
    }
    // One line that shrinks to fit (down to 70%); the chip keeps its size.
    return Row(mainAxisSize: MainAxisSize.min, children: [
      PIcon(PIcons.moon, size: dp(40), color: SereneColors.on),
      SizedBox(width: dp(14)),
      Flexible(child: SereneFitLabel(text, key: const ValueKey('sleep-chip-text'), style: _inter(34, color: SereneColors.on).tabular, textAlign: TextAlign.start)),
    ]);
  }
}

/// The current line filled word by word: sung words in the line's own colour,
/// the rest soft. One Text.rich; it rebuilds only when the word count changes.
class _WordFill extends ConsumerWidget {
  const _WordFill({required this.words, required this.offsetMs});
  final List<LyricWord> words;
  final int offsetMs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sung = ref.watch(playerSnapshotProvider.select((a) {
      final p = a.value?.position;
      return p == null ? 0 : wordsSung(words, lyricsClock(p, offsetMs).inMilliseconds);
    }));
    return Text.rich(
      TextSpan(children: [
        for (var i = 0; i < words.length; i++)
          TextSpan(
            text: words[i].text + (i < words.length - 1 && !words[i].text.endsWith(' ') ? ' ' : ''),
            style: TextStyle(color: i < sung ? SereneColors.on : SereneColors.ink52),
          ),
      ]),
    );
  }
}

class _LookTween extends Tween<CoverLook> {
  _LookTween({required CoverLook end}) : super(begin: end, end: end);
  @override
  CoverLook lerp(double t) => CoverLook.lerp(begin!, end!, t);
}

/// A round tap area with a bare icon (the mockup's header icons).
class _Tap extends StatelessWidget {
  const _Tap({required this.label, required this.size, required this.onTap, required this.child});
  final String label;
  final double size;
  final VoidCallback? onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) => Tooltip(
        message: label,
        child: SerenePressable(
          shape: const CircleBorder(),
          semanticLabel: label,
          onTap: onTap,
          width: size,
          height: size,
          alignment: Alignment.center,
          child: child,
        ),
      );
}

/// Title words land one after another with a short blur (open.html `.op-w`).
class _ArrivingWords extends StatelessWidget {
  const _ArrivingWords({required this.words, required this.t, required this.active, required this.style});
  final List<String> words;
  final double t;
  final bool active;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final text = words.join(' ');
    if (t >= 1) {
      return SereneMarquee(text, active: active, textAlign: TextAlign.center, style: style);
    }
    final spans = <InlineSpan>[];
    for (var i = 0; i < words.length; i++) {
      final k = _iv(t, 0.28 + i * 0.056, 0.41 + i * 0.056, SereneMotion.enter);
      final sigma = (1 - k) * dp(6);
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: Opacity(
          opacity: k,
          child: ImageFiltered(
            enabled: sigma > 0.05,
            imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: Text(words[i], style: style),
          ),
        ),
      ));
      if (i < words.length - 1) spans.add(TextSpan(text: ' ', style: style));
    }
    // Still arriving: the words land centred on one line; the marquee takes over once they are in.
    return Text.rich(TextSpan(children: spans), textAlign: TextAlign.center, maxLines: 1, softWrap: false, overflow: TextOverflow.clip);
  }
}

/// The transport row: shuffle, previous, play/pause (the big disc), next, repeat.
/// Sizes are real dp from [SereneSizes]; the disc has a little room round it
/// for the buffering arc.
/// Room around the play button (each side, real dp) for the buffering arc.
const double _playHalo = 4;

class _Controls extends ConsumerWidget {
  const _Controls({required this.snapshot, required this.onSkip});
  final PlayerSnapshot snapshot;

  /// true for next, false for previous.
  final void Function(bool next) onSkip;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backend = ref.read(playingBackendProvider);
    final q = snapshot.queue;
    final shuffle = q?.shuffle ?? false;
    final repeat = q?.repeat ?? RepeatMode.off;
    final disc = SereneFit.realDp(context, SereneSizes.npPlayDisc);
    final skipBox = SereneFit.realDp(context, SereneSizes.iconButton);
    final skipGlyph = SereneFit.realDp(context, SereneSizes.iconButtonGlyph);
    Widget skip(String label, Object icon, bool next) => SerenePressable(
          shape: const CircleBorder(),
          semanticLabel: label,
          onTap: () => onSkip(next),
          width: skipBox,
          height: skipBox,
          alignment: Alignment.center,
          child: PIcon(icon, size: skipGlyph),
        );
    return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, crossAxisAlignment: CrossAxisAlignment.center, children: [
      ModeToggle(
        icon: PIcons.shuffle,
        on: shuffle,
        semanticLabel: shuffle ? 'Shuffle on' : 'Shuffle',
        onTap: () => backend.setShuffle(!shuffle),
      ),
      skip('Previous', PIcons.previous, false),
      // The disc is a little larger so the buffering arc has room.
      SizedBox.square(
        dimension: disc + SereneFit.realDp(context, _playHalo * 2),
        child: Center(
          child: WaitingForNetwork(
            builder: (context, waiting) => SerenePlayPauseButton(
              playing: snapshot.playing,
              size: disc,
              buffering: snapshot.buffering || waiting,
              onPressed: backend.playPause,
            ),
          ),
        ),
      ),
      skip('Next', PIcons.next, true),
      SereneHintTarget(id: 'np.repeat', text: 'Tap twice to repeat just this song.', child: ModeToggle(
        icon: PIcons.repeat,
        on: repeat != RepeatMode.off,
        inside: repeat == RepeatMode.one ? '1' : null,
        insideNumber: true,
        glyphScale: 1.3,
        semanticLabel: switch (repeat) { RepeatMode.off => 'Repeat', RepeatMode.all => 'Repeat all', RepeatMode.one => 'Repeat one' },
        onTap: () => backend.setRepeat(QueueController.nextRepeat(repeat)),
      )),
    ]);
  }
}

/// Straight progress bar of the lyrics view (finale.html `#fn-prog`): tap or
/// drag to seek. The bar sits on top, the two times in a row under it, so the
/// block is one column that never reaches into the controls below. It follows
/// the position by itself.
class _ProgressBar extends ConsumerStatefulWidget {
  const _ProgressBar();
  @override
  ConsumerState<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends ConsumerState<_ProgressBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final snapshot = snapshotOf(ref);
    final total = durationOf(snapshot);
    final p = _drag ?? progressOf(snapshot);
    final shown = total == null ? snapshot.position : total * p;
    final timeStyle = _inter(32, color: SereneColors.ink2).tabular;
    void at(double x, double w) => setState(() => _drag = (x / w).clamp(0.0, 1.0));
    Future<void> commit() async {
      final d = _drag;
      setState(() => _drag = null);
      if (d == null || total == null) return;
      await ref.read(playingBackendProvider).seek(total * d);
    }

    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return Column(mainAxisSize: MainAxisSize.min, children: [
        GestureDetector(
          key: const ValueKey('np-lyrics-bar'),
          behavior: HitTestBehavior.opaque,
          onTapDown: total == null ? null : (d) => at(d.localPosition.dx, w),
          onTapUp: total == null ? null : (_) => commit(),
          onHorizontalDragUpdate: total == null ? null : (d) => at(d.localPosition.dx, w),
          onHorizontalDragEnd: total == null ? null : (_) => commit(),
          child: SizedBox(
            height: dp(40),
            width: w,
            child: Stack(children: [
              Positioned(left: 0, right: 0, top: 0, height: dp(12), child: DecoratedBox(decoration: ShapeDecoration(color: SereneColors.ink16, shape: const StadiumBorder()))),
              Positioned(left: 0, width: w * p, top: 0, height: dp(12), child: DecoratedBox(decoration: ShapeDecoration(color: SereneColors.on, shape: const StadiumBorder()))),
            ]),
          ),
        ),
        Row(children: [
          Text(sereneDuration(shown), key: const ValueKey('np-lyrics-pos'), maxLines: 1, softWrap: false, style: timeStyle),
          const Spacer(),
          _EndTime(total: total, shown: shown, style: timeStyle),
        ]),
      ]);
    });
  }
}

// ---------------------------------------------------------------- lyrics

class _LyricsArea extends ConsumerWidget {
  const _LyricsArea({required this.track, required this.reveal, required this.onPull, required this.onPullEnd});
  final Track? track;
  final double reveal;

  /// The lyrics are at their top and the finger keeps pulling down: this much.
  final ValueChanged<double> onPull;

  /// That pull ended.
  final VoidCallback onPullEnd;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track;
    Widget message(String text) => Align(
          alignment: Alignment.topLeft,
          child: Padding(padding: EdgeInsets.only(top: dp(180)), child: Text(text, style: _inter(60, w: FontWeight.w700, color: SereneColors.ink52, ls: -0.02, height: 1.2))),
        );
    if (t == null) return Opacity(opacity: reveal, child: message('Nothing playing'));
    final async = ref.watch(lyricsProvider(t.id));
    final Widget child = async.when(
      skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
      loading: () => message('Finding lyrics'),
      error: (_, _) => message('Couldn\'t load lyrics'),
      data: (l) => _lyricsBody(ref, l),
    );
    // The list ends where the progress bar starts: its last rows fade out
    // there instead of running under the bar.
    return Opacity(opacity: reveal, child: ClipRect(child: _fadeBottom(child)));
  }

  /// A soft fade over the bottom edge of the lyric list.
  static Widget _fadeBottom(Widget child) => ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (r) {
          final from = r.height <= 0 ? 1.0 : (1 - dp(150) / r.height).clamp(0.0, 1.0);
          return LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [Color(0xFFFFFFFF), Color(0xFFFFFFFF), Color(0x00FFFFFF)],
            stops: [0, from, 1],
          ).createShader(r);
        },
        child: child,
      );

  Widget _lyricsBody(WidgetRef ref, Lyrics? l) {
    Widget message(String text) => Padding(
          padding: EdgeInsets.only(top: dp(180)),
          child: Text(text, style: _inter(60, w: FontWeight.w700, color: SereneColors.ink52, ls: -0.02, height: 1.2)),
        );
    if (l == null) return message('No lyrics for this song');
    if (l.instrumental) return message('Instrumental');
    if (l.synced.isNotEmpty) {
      final offset = track == null ? 0 : ref.watch(lyricsOffsetProvider(track!.id));
      // Only the line number is watched, so the area rebuilds when the line changes.
      final backend = ref.read(playingBackendProvider);
      final i = ref.watch(playerSnapshotProvider.select((a) {
        final p = a.value?.position;
        return p == null ? null : backend.lyricsLineAt(l, lyricsClock(p, offset));
      }));
      final words = track == null ? const <int, List<LyricWord>>{} : (ref.watch(lyricWordsProvider(track!.id)).value ?? const <int, List<LyricWord>>{});
      return SyncedLyrics(lines: l.synced, current: i, reveal: reveal, offsetMs: offset, words: words, onPull: onPull, onPullEnd: onPullEnd);
    }
    final plain = l.plain?.trim();
    if (plain == null || plain.isEmpty) return message('No lyrics for this song');
    // At the top, pulling down hands the swipe to the page (closes Now Playing).
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n is OverscrollNotification && n.overscroll < 0 && n.dragDetails != null) onPull(-n.overscroll);
        if (n is ScrollEndNotification) onPullEnd();
        return false;
      },
      child: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: EdgeInsets.only(bottom: dp(120)),
        child: Text(plain, style: _inter(44, w: FontWeight.w700, color: SereneColors.ink80, height: 1.4)),
      ),
    );
  }
}

/// Line states (#37): the current line clear (amber), the next one soft, the
/// rest ahead softer, lines already sung faded.
Color _lineColour(int i, int cur) {
  if (i == cur) return SereneColors.on;
  if (cur < 0) return SereneColors.ink52;
  if (i < cur) return SereneColors.ink3;
  if (i == cur + 1) return SereneColors.ink70;
  return SereneColors.ink52;
}

/// Time-synced lines in 180 px slots; the current line sits in the second
/// slot, turns amber, and the list glides (0.5 s power2.inOut). Tap a line to
/// jump there.
class SyncedLyrics extends ConsumerStatefulWidget {
  const SyncedLyrics({super.key, required this.lines, required this.current, this.reveal = 1, this.offsetMs = 0, this.words = const {}, this.onPull, this.onPullEnd});
  final List<LrcLine> lines;
  final int? current;

  /// The song's timing nudge (ms); tapping a line seeks to where it sounds.
  final int offsetMs;
  final double reveal;

  /// Word timings by line start (ms); the current line fills word by word.
  final Map<int, List<LyricWord>> words;

  /// With the lines at their top, a pull down is handed on (closes the page).
  final ValueChanged<double>? onPull;
  final VoidCallback? onPullEnd;

  @override
  ConsumerState<SyncedLyrics> createState() => _SyncedLyricsState();
}

class _SyncedLyricsState extends ConsumerState<SyncedLyrics> with SingleTickerProviderStateMixin {
  int? _pressed;

  // The lines' vertical offset. It follows the current line, except while
  // the listener scrolls by finger; then it goes back a few seconds later.
  late final AnimationController _off = AnimationController.unbounded(vsync: this);
  bool _started = false;
  bool _free = false;
  bool _dragging = false;
  bool _atTop = false; // the drag began with the lines at their top
  bool _pulling = false; // and it is now pulling down: the page owns it
  Timer? _back;
  double _follow = 0, _min = 0, _max = 0;

  static const _backAfter = Duration(seconds: 3);

  @override
  void dispose() {
    _back?.cancel();
    _off.dispose();
    super.dispose();
  }

  void _settle(double to, {Duration ms = SereneMotion.arriveShort}) {
    if ((_off.value - to).abs() < 0.5) {
      _off.value = to;
      return;
    }
    _off.animateTo(to, duration: ms, curve: SereneMotion.power2InOut);
  }

  void _goBack() {
    _back?.cancel();
    _free = false;
    _settle(_follow, ms: SereneMotion.arriveLong);
  }

  void _armBack() {
    _back?.cancel();
    _back = Timer(_backAfter, () {
      if (mounted && !_dragging) _goBack();
    });
  }

  void _clampListener() {
    final v = _off.value;
    if (_free && (v < _min || v > _max)) {
      _off.stop();
      _off.value = v.clamp(_min, _max);
    }
  }

  @override
  void initState() {
    super.initState();
    _off.addListener(_clampListener);
  }

  @override
  Widget build(BuildContext context) {
    final backend = ref.read(playingBackendProvider);
    final style = _inter(60, w: FontWeight.w700, ls: -0.02, height: 1.2);
    return LayoutBuilder(builder: (context, c) {
      // Slot heights: 180 px, more for lines that wrap past two rows.
      final tops = <double>[];
      var y = 0.0;
      for (final line in widget.lines) {
        tops.add(y);
        final tp = TextPainter(text: TextSpan(text: line.text, style: style), textDirection: TextDirection.ltr, textScaler: MediaQuery.textScalerOf(context))..layout(maxWidth: c.maxWidth);
        y += math.max(dp(180), tp.height + dp(36));
        tp.dispose();
      }
      final cur = widget.current ?? -1;
      final follow = cur <= 0 ? dp(180) : dp(180) - tops[cur];
      // Scroll limits: first line can sit at the current-line spot, the last line likewise.
      _max = dp(180);
      _min = tops.isEmpty ? _max : math.min(_max, dp(180) - tops.last);
      if (!_started) {
        _started = true;
        _follow = follow;
        _off.value = follow;
      } else if (follow != _follow) {
        _follow = follow;
        if (!_free) WidgetsBinding.instance.addPostFrameCallback((_) => mounted && !_free ? _settle(_follow) : null);
      }
      return GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: (_) {
          _back?.cancel();
          _off.stop();
          _free = true;
          _dragging = true;
          _pulling = false;
          _atTop = widget.onPull != null && _off.value >= _max - 0.5;
        },
        onVerticalDragUpdate: (d) {
          if (_atTop && (_pulling || d.delta.dy > 0)) {
            _pulling = true;
            widget.onPull!(d.delta.dy);
            return;
          }
          _off.value = (_off.value + d.delta.dy).clamp(_min - dp(60), _max + dp(60));
        },
        onVerticalDragEnd: (d) {
          _dragging = false;
          if (_pulling) {
            _pulling = false;
            _free = false;
            widget.onPullEnd?.call();
            return;
          }
          final v = _off.value;
          if (v < _min || v > _max) {
            _off.animateTo(v.clamp(_min, _max), duration: SereneMotion.medium, curve: SereneMotion.expoOut);
            _armBack();
            return;
          }
          _off
              .animateWith(ClampingScrollSimulation(position: v, velocity: d.primaryVelocity ?? 0))
              .whenCompleteOrCancel(() {
            if (_free && !_dragging) _armBack();
          });
        },
        onVerticalDragCancel: () {
          _dragging = false;
          if (_pulling) {
            _pulling = false;
            _free = false;
            widget.onPullEnd?.call();
            return;
          }
          _armBack();
        },
        child: AnimatedBuilder(
          animation: _off,
          builder: (context, _) {
            final dy = _off.value;
            return Stack(clipBehavior: Clip.hardEdge, children: [
              for (var i = 0; i < widget.lines.length; i++)
                if (tops[i] + dy > -dp(400) && tops[i] + dy < c.maxHeight + dp(200))
                  Positioned(
                    left: 0,
                    width: c.maxWidth,
                    top: tops[i] + dy,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapDown: (_) => setState(() => _pressed = i),
                      onTapCancel: () => setState(() => _pressed = null),
                      onTap: () {
                        setState(() => _pressed = null);
                        backend.seek(Duration(milliseconds: math.max(0, widget.lines[i].startMs.toInt() - widget.offsetMs)));
                        // Jumping to a line hands the scroll back to the song.
                        _back?.cancel();
                        _free = false;
                      },
                      child: AnimatedScale(
                        scale: _pressed == i ? 0.97 : 1,
                        alignment: Alignment.centerLeft,
                        duration: _pressed == i ? SereneMotion.fast : SereneMotion.short,
                        curve: _pressed == i ? SereneMotion.enter : SereneMotion.expoOut,
                        child: AnimatedDefaultTextStyle(
                          duration: SereneMotion.medium,
                          style: style.copyWith(color: _lineColour(i, cur)),
                          child: i == cur && widget.words[widget.lines[i].startMs.toInt()] != null
                              ? _WordFill(words: widget.words[widget.lines[i].startMs.toInt()]!, offsetMs: widget.offsetMs)
                              : Text(widget.lines[i].text.isEmpty ? '…' : widget.lines[i].text),
                        ),
                      ),
                    ),
                  ),
            ]);
          },
        ),
      );
    });
  }
}

/// Tapping an artist line opens the artist page on the root navigator, above Now Playing.
Widget _artistTap(BuildContext context, Track? t, Widget child) {
  if (t == null) return child;
  return Semantics(
    button: true,
    label: 'Go to artist',
    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => openTrackArtist(context, t, root: true), child: child),
  );
}

/// Turns the cover while painting. Rebuilding a widget each frame instead would lay
/// out and paint the whole page: everything on it lives in one LayoutBuilder.
class CoverTurn extends FlowDelegate {
  CoverTurn(this.turns) : super(repaint: turns);
  final ValueListenable<double> turns;

  @override
  void paintChildren(FlowPaintingContext context) {
    final c = context.size.center(Offset.zero);
    context.paintChild(
      0,
      transform: Matrix4.translationValues(c.dx, c.dy, 0)
        ..rotateZ(turns.value * 2 * math.pi)
        ..translateByDouble(-c.dx, -c.dy, 0, 1),
    );
  }

  @override
  bool shouldRepaint(CoverTurn old) => old.turns != turns;
}
