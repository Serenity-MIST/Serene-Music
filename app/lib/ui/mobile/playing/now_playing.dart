/// Now Playing, laid out from the concept video (`open.html` for the cover
/// view, `finale.html` for the lyrics view). Every number is a mockup pixel
/// on the 1080 × 1920 phone, turned into Flutter units with `dp()`.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show LrcLine, Lyrics, RepeatMode, Track;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/state/queue_providers.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/nav.dart' show openTrackArtist;

import 'calm_mode.dart';
import 'icons.dart';
import 'menu_sheet.dart';
import 'parts.dart';
import 'covers.dart' show coverLookReadyProvider;
import 'playing_backend.dart';
import 'queue_sheet.dart';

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
  Duration get transitionDuration => const Duration(milliseconds: 750);
  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 450);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) =>
      Material(type: MaterialType.transparency, child: NowPlayingPage(coverFrom: cover));

  @override
  Widget buildTransitions(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    final from = pill;
    if (from == null) {
      return SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero)
            .animate(CurvedAnimation(parent: animation, curve: SereneMotion.expoOut, reverseCurve: Curves.easeOutCubic)),
        child: child,
      );
    }
    final a = CurvedAnimation(parent: animation, curve: SereneMotion.power2InOut, reverseCurve: Curves.easeOutCubic);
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

double _iv(double t, double a, double b, [Curve c = Curves.linear]) =>
    c.transform(((t - a) / (b - a)).clamp(0.0, 1.0));


TextStyle _inter(double px, {FontWeight w = FontWeight.w400, Color color = SereneColors.ink, double ls = 0, double? height}) => TextStyle(
      fontFamily: SereneType.row.fontFamily,
      fontSize: dp(px),
      fontWeight: w,
      color: color,
      letterSpacing: dp(px * ls),
      height: height,
    );

// ---------------------------------------------------------------- page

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
  late final _arrive = AnimationController(vsync: this, duration: const Duration(milliseconds: 1250))..forward();
  late final _lyr = AnimationController(vsync: this, duration: const Duration(milliseconds: 700), value: widget.showLyrics ? 1 : 0);
  late final _lyrCurve = CurvedAnimation(parent: _lyr, curve: SereneMotion.power2InOut);
  double _drag = 0;
  bool _calmOn = false;

  // Ring seek: where the finger is (0..1), kept until the player catches up.
  double? _seek;
  bool _seekSent = false;

  double _shownProgress(PlayerSnapshot s) {
    final want = _seek;
    if (want == null) return progressOf(s);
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
    return want;
  }

  Future<void> _seekTo(PlayerSnapshot s, double p) async {
    final total = durationOf(s);
    if (total == null) {
      setState(() => _seek = null);
      return;
    }
    setState(() => _seekSent = true);
    await ref.read(playingBackendProvider).seek(total * p);
    // Let go of the shown position even if the player never reports back.
    Future<void>.delayed(const Duration(seconds: 2), () {
      if (mounted && _seekSent) {
        setState(() {
          _seek = null;
          _seekSent = false;
        });
      }
    });
  }

  @override
  void dispose() {
    _lyrCurve.dispose();
    _arrive.dispose();
    _lyr.dispose();
    super.dispose();
  }

  void _toggleLyrics() => _lyr.status == AnimationStatus.forward || _lyr.value == 1 ? _lyr.reverse() : _lyr.forward();

  Future<void> _openCalm(Offset origin, double startRadius) async {
    setState(() => _calmOn = true);
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted) return;
    await openCalm(context, origin: origin, startRadius: startRadius);
    if (mounted) setState(() => _calmOn = false);
  }

  @override
  Widget build(BuildContext context) {
    final s = snapshotOf(ref);
    final t = s.track;
    final route = ModalRoute.of(context);
    final routeAnim = route?.animation ?? kAlwaysCompleteAnimation;
    return LayoutBuilder(builder: (context, c) {
      final f = _Frame(c.biggest);
      Widget page = AnimatedBuilder(
        animation: Listenable.merge([_arrive, _lyrCurve, routeAnim]),
        builder: (context, _) => _build(context, f, s, t, routeAnim),
      );
      page = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragUpdate: (d) => setState(() => _drag = math.max(0, _drag + d.delta.dy)),
        onVerticalDragEnd: (d) {
          if (_drag > c.maxHeight * 0.22 || (d.primaryVelocity ?? 0) > 900) {
            Navigator.of(context).maybePop();
          } else {
            setState(() => _drag = 0);
          }
        },
        child: page,
      );
      if (_drag > 0) page = Transform.translate(offset: Offset(0, _drag), child: page);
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
    final from = queue?.context?.title;

    // Cover rect: big (open.html) → small (finale.html header).
    final big = Rect.fromLTWH(f.x(160), f.y(320, 0.3), f.x(760), f.x(760));
    final small = Rect.fromLTWH(f.x(80), f.y(200), f.x(120), f.x(120));
    var coverRect = Rect.lerp(big, small, L)!;
    if (flying) {
      final k = (routeAnim.status == AnimationStatus.reverse ? Curves.easeOutCubic : SereneMotion.power2InOut).transform(r);
      coverRect = Rect.lerp(widget.coverFrom, coverRect, k)!;
    }
    final ringBox = coverRect.inflate(coverRect.width * 42 / 760);
    final ringOpacity = _iv(a, 0.2, 0.6) * (1 - _iv(L, 0, 0.45)) * (flying ? _iv(r, 0.7, 1) : 1);
    final ringScale = 0.94 + 0.06 * _iv(a, 0.2, 0.75, SereneMotion.expoOut);

    final coverView = 1 - _iv(L, 0, 0.45);
    final lyricView = _iv(L, 0.45, 1);
    final ctlTop = ui.lerpDouble(f.y(1420, 0.55), f.y(1560, 0.55), L)!;
    final chipTop = ui.lerpDouble(f.y(1650, 0.55), f.y(1770, 0.55), L)!;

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
              child: _TintGlow(colour: lk.calmBlobs[0], playing: s.playing),
            ),
          ),
        ),

        // Header.
        Positioned(
          left: f.x(44),
          top: f.y(92),
          child: _Tap(
            label: 'Close',
            size: f.x(96),
            onTap: () => Navigator.of(context).maybePop(),
            child: PIcon(PIcons.chevronDown, size: f.x(56)),
          ),
        ),
        Positioned(
          left: f.x(160),
          width: f.x(760),
          top: f.y(122),
          child: Opacity(
            opacity: _iv(a, 0.1, 0.4),
            child: Text(
              from == null ? 'Now playing' : 'Playing from $from',
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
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
              child: _Tap(
                label: 'More',
                size: f.x(96),
                onTap: t == null ? null : () => showPlayingMenu(context, ref),
                child: PIcon(PIcons.more, size: f.x(56)),
              ),
            ),
          ),

        // Ring + cover.
        Positioned.fromRect(
          rect: ringBox,
          child: Transform.scale(
            scale: ringScale,
            child: CustomPaint(
              painter: RingPainter(
                progress: _shownProgress(s),
                radius: ringBox.width * 412 / 844,
                stroke: ringBox.width * 10 / 844,
                opacity: ringOpacity,
                knob: _seek != null && !_seekSent ? ringBox.width * 34 / 844 : 0,
              ),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: coverRect,
          child: DecoratedBox(
            decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [
              BoxShadow(
                color: Color.fromRGBO(0, 0, 0, 0.45 * (1 - L) * (flying ? r : 1)),
                offset: Offset(0, dp(40) * (1 - L)),
                blurRadius: dp(80) * (1 - L),
              ),
            ]),
            child: CoverArt(
              image: t == null ? null : coverImageFor(t),
              cover: coverPaintFor(t),
              size: coverRect.width,
            ),
          ),
        ),

        // Drag round the ring (or tap it) to seek.
        if (coverView > 0.95 && !flying && t != null)
          Positioned.fromRect(
            rect: ringBox,
            child: RingSeek(
              radius: ringBox.width * 412 / 844,
              band: (dp(90), dp(56)),
              onChanged: (p) => setState(() {
                _seek = p;
                _seekSent = false;
              }),
              onEnd: (p) => _seekTo(s, p),
            ),
          ),

        // Cover view: title, artist, time.
        if (coverView > 0) ..._titleBlock(f, s, t, a, coverView),

        // Lyrics view: small header, lines, progress bar.
        if (lyricView > 0) ...[
          Positioned(
            left: f.x(228),
            right: f.x(80),
            top: f.y(214),
            child: Opacity(
              opacity: lyricView,
              child: Text(t?.title ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: _inter(40, w: FontWeight.w700)),
            ),
          ),
          Positioned(
            left: f.x(228),
            right: f.x(80),
            top: f.y(266),
            child: Opacity(
              opacity: lyricView,
              child: _artistTap(context, t, Text(t?.artistDisplay ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: _inter(30, color: SereneColors.ink2))),
            ),
          ),
          Positioned(
            left: f.x(80),
            top: f.y(380),
            width: f.x(920),
            height: f.y(1060, 0.55) - f.y(0),
            child: _LyricsArea(track: t, position: s.position, reveal: lyricView),
          ),
          Positioned(
            left: f.x(80),
            top: f.y(1460, 0.55),
            width: f.x(920),
            child: Opacity(opacity: lyricView, child: _ProgressBar(snapshot: s)),
          ),
        ],

        // Controls pill.
        Positioned(
          left: f.x(80),
          top: ctlTop,
          width: f.x(920),
          height: f.x(170),
          child: Opacity(
            opacity: _iv(a, 0.45, 0.75),
            child: Transform(
              alignment: Alignment.center,
              transform: Matrix4.diagonal3Values(0.6 + 0.4 * _iv(a, 0.45, 0.95, SereneMotion.expoOut), 1, 1),
              child: _Controls(snapshot: s),
            ),
          ),
        ),

        // Chips: Lyrics, Calm, heart, Queue.
        ..._chips(f, s, t, a, chipTop, L),

        if (s.lastError != null)
          Positioned(
            left: f.x(80),
            right: f.x(80),
            top: chipTop + f.x(112),
            child: Center(child: GentleError(s.lastError!)),
          ),
      ]),
    );
  }

  List<Widget> _titleBlock(_Frame f, PlayerSnapshot s, Track? t, double a, double v) {
    final total = durationOf(s);
    final words = (t?.title ?? 'Nothing playing').split(' ');
    return [
      Positioned(
        left: f.x(80),
        width: f.x(920),
        top: f.y(1170, 0.55),
        child: Opacity(
          opacity: v,
          child: _ArrivingWords(words: words, t: a, style: _inter(64, w: FontWeight.w700, ls: -0.02)),
        ),
      ),
      Positioned(
        left: f.x(80),
        width: f.x(920),
        top: f.y(1256, 0.55),
        child: Opacity(
          opacity: v * _iv(a, 0.45, 0.65),
          child: _artistTap(context, t, Text(t?.artistDisplay ?? '', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: _inter(36, color: SereneColors.ink2))),
        ),
      ),
      Positioned(
        left: f.x(80),
        width: f.x(920),
        top: f.y(1324, 0.55),
        child: Opacity(
          opacity: v * _iv(a, 0.5, 0.7),
          child: Text(
            t == null ? '' : '${formatClock(_seek == null || total == null ? s.position : total * _seek!)} / ${total == null ? '--:--' : formatClock(total)}',
            textAlign: TextAlign.center,
            style: _inter(30, color: SereneColors.ink2),
          ),
        ),
      ),
    ];
  }

  List<Widget> _chips(_Frame f, PlayerSnapshot s, Track? t, double a, double top, double L) {
    final liked = t == null ? false : (ref.watch(trackLikedProvider(t.id)).value ?? false);
    Widget chip(int i, double left, double width, Widget child, {required String label, VoidCallback? onTap, Color bg = SereneColors.fill, GlobalKey? key}) {
      final k = _iv(a, 0.55 + i * 0.05, 0.9 + i * 0.05, SereneMotion.expoOut);
      return Positioned(
        left: f.x(left),
        top: top,
        width: f.x(width),
        height: f.x(96),
        child: Opacity(
          opacity: _iv(a, 0.55 + i * 0.05, 0.75 + i * 0.05),
          child: Transform.scale(
            scale: 0.8 + 0.2 * k,
            child: Semantics(
              button: true,
              label: label,
              child: GestureDetector(
                key: key,
                behavior: HitTestBehavior.opaque,
                onTap: onTap,
                child: DecoratedBox(
                  decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
                  child: Center(child: child),
                ),
              ),
            ),
          ),
        ),
      );
    }

    Widget label(Object svg, String text, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
          PIcon(svg, size: f.x(40), color: color),
          SizedBox(width: f.x(14)),
          Text(text, style: _inter(30, color: color)),
        ]);

    final lyricsColor = Color.lerp(SereneColors.ink80, SereneColors.ink, L)!;
    final calmKey = GlobalKey();
    return [
      chip(0, 131, 220, label(PIcons.lyrics, 'Lyrics', lyricsColor),
          label: L > 0.5 ? 'Hide lyrics' : 'Lyrics', bg: Color.lerp(SereneColors.fill, SereneColors.ink20, L)!, onTap: t == null ? null : _toggleLyrics),
      chip(
        1,
        375,
        210,
        TweenAnimationBuilder<double>(
          tween: Tween(end: _calmOn ? 1 : 0),
          duration: const Duration(milliseconds: 250),
          curve: SereneMotion.expoOut,
          builder: (_, k, _) => label(PIcons.calm, 'Calm', Color.lerp(SereneColors.ink80, SereneColors.ground, k)!),
        ),
        label: 'Calm mode',
        bg: _calmOn ? SereneColors.amber : SereneColors.fill,
        key: calmKey,
        onTap: t == null
            ? null
            : () {
                // The colours flood out of the cover.
                final box = context.findRenderObject() as RenderBox?;
                final big = Rect.fromLTWH(f.x(160), f.y(320, 0.3), f.x(760), f.x(760));
                final small = Rect.fromLTWH(f.x(80), f.y(200), f.x(120), f.x(120));
                final cover = Rect.lerp(big, small, L)!;
                final origin = box == null ? cover.center : box.localToGlobal(cover.center);
                _openCalm(origin, L > 0.5 ? 0 : cover.width / 2);
              },
      ),
      chip(2, 609, 96, PIcon(liked ? PIcons.heartFilled : PIcons.heart, size: f.x(40), color: liked ? SereneColors.amber : SereneColors.ink80),
          label: liked ? 'Unlike' : 'Like', onTap: t == null ? null : () => toggleLike(ref, t.id, liked)),
      chip(3, 729, 220, label(PIcons.queue, 'Queue', SereneColors.ink80),
          label: 'Queue', onTap: () => showSereneSheet<void>(context, builder: (_) => const QueueSheet())),
    ];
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
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: Tooltip(
          message: label,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onTap,
            child: SizedBox.square(dimension: size, child: Center(child: child)),
          ),
        ),
      );
}

/// Title words land one after another with a short blur (open.html `.op-w`).
class _ArrivingWords extends StatelessWidget {
  const _ArrivingWords({required this.words, required this.t, required this.style});
  final List<String> words;
  final double t;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final text = words.join(' ');
    if (t >= 1) {
      return Text(text, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
    }
    final spans = <InlineSpan>[];
    for (var i = 0; i < words.length; i++) {
      final k = _iv(t, 0.28 + i * 0.056, 0.41 + i * 0.056, Curves.easeOut);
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
    return Text.rich(TextSpan(children: spans), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis);
  }
}

/// The 920 × 170 controls pill: shuffle, previous, play/pause, next, repeat.
class _Controls extends ConsumerWidget {
  const _Controls({required this.snapshot});
  final PlayerSnapshot snapshot;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backend = ref.read(playingBackendProvider);
    final q = snapshot.queue;
    final shuffle = q?.shuffle ?? false;
    final repeat = q?.repeat ?? RepeatMode.off;
    Widget at(double left, double top, double box, String label, VoidCallback onTap, Widget child) => Positioned(
          left: dp(left) - dp((96 - box) / 2),
          top: dp(top) - dp((96 - box) / 2),
          child: _Tap(label: label, size: dp(96), onTap: onTap, child: child),
        );
    return DecoratedBox(
      decoration: const ShapeDecoration(color: SereneColors.ink7, shape: StadiumBorder()),
      child: Stack(children: [
        at(62, 57, 56, shuffle ? 'Shuffle on' : 'Shuffle', () => backend.setShuffle(!shuffle),
            PIcon(PIcons.shuffle, size: dp(56), color: shuffle ? SereneColors.amber : SereneColors.ink2)),
        at(214, 53, 64, 'Previous', backend.previous, PIcon(PIcons.previous, size: dp(64))),
        Positioned(
          left: dp(350),
          top: dp(20),
          width: dp(220),
          height: dp(130),
          child: Semantics(
            button: true,
            label: snapshot.playing ? 'Pause' : 'Play',
            child: GestureDetector(
              onTap: backend.playPause,
              child: DecoratedBox(
                decoration: const ShapeDecoration(color: SereneColors.ink, shape: StadiumBorder()),
                child: Center(child: PIcon(snapshot.playing ? PIcons.pause : PIcons.play, size: dp(60), color: SereneColors.ground)),
              ),
            ),
          ),
        ),
        at(642, 53, 64, 'Next', backend.next, PIcon(PIcons.next, size: dp(64))),
        at(802, 57, 56, switch (repeat) { RepeatMode.off => 'Repeat', RepeatMode.all => 'Repeat all', RepeatMode.one => 'Repeat one' },
            () => backend.setRepeat(QueueController.nextRepeat(repeat)),
            PIcon(repeatSvg(repeat), size: dp(56), color: repeat == RepeatMode.off ? SereneColors.ink2 : SereneColors.amber)),
      ]),
    );
  }
}

/// Straight progress bar of the lyrics view (finale.html `#fn-prog`): tap or
/// drag to seek.
class _ProgressBar extends ConsumerStatefulWidget {
  const _ProgressBar({required this.snapshot});
  final PlayerSnapshot snapshot;
  @override
  ConsumerState<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends ConsumerState<_ProgressBar> {
  double? _drag;

  @override
  Widget build(BuildContext context) {
    final total = durationOf(widget.snapshot);
    final p = _drag ?? progressOf(widget.snapshot);
    void at(double x, double w) => setState(() => _drag = (x / w).clamp(0.0, 1.0));
    Future<void> commit() async {
      final d = _drag;
      setState(() => _drag = null);
      if (d == null || total == null) return;
      await ref.read(playingBackendProvider).seek(total * d);
    }

    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: total == null ? null : (d) => at(d.localPosition.dx, w),
        onTapUp: total == null ? null : (_) => commit(),
        onHorizontalDragUpdate: total == null ? null : (d) => at(d.localPosition.dx, w),
        onHorizontalDragEnd: total == null ? null : (_) => commit(),
        child: SizedBox(
          height: dp(80),
          child: Stack(children: [
            Positioned(left: 0, right: 0, top: 0, height: dp(12), child: const DecoratedBox(decoration: ShapeDecoration(color: SereneColors.ink16, shape: StadiumBorder()))),
            Positioned(left: 0, width: w * p, top: 0, height: dp(12), child: const DecoratedBox(decoration: ShapeDecoration(color: SereneColors.amber, shape: StadiumBorder()))),
            Positioned(left: 0, top: dp(30), child: Text(formatClock(total == null ? widget.snapshot.position : total * p), style: _inter(28, color: SereneColors.ink2))),
            Positioned(right: 0, top: dp(30), child: Text(total == null ? '--:--' : formatClock(total), style: _inter(28, color: SereneColors.ink2))),
          ]),
        ),
      );
    });
  }
}

// ---------------------------------------------------------------- lyrics

class _LyricsArea extends ConsumerWidget {
  const _LyricsArea({required this.track, required this.position, required this.reveal});
  final Track? track;
  final Duration position;
  final double reveal;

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
      loading: () => message('Finding lyrics'),
      error: (_, _) => message('Couldn\'t load lyrics'),
      data: (l) => _lyricsBody(ref, l),
    );
    return Opacity(opacity: reveal, child: ClipRect(child: child));
  }

  Widget _lyricsBody(WidgetRef ref, Lyrics? l) {
    Widget message(String text) => Padding(
          padding: EdgeInsets.only(top: dp(180)),
          child: Text(text, style: _inter(60, w: FontWeight.w700, color: SereneColors.ink52, ls: -0.02, height: 1.2)),
        );
    if (l == null) return message('No lyrics for this song');
    if (l.instrumental) return message('Instrumental');
    if (l.synced.isNotEmpty) {
      final i = ref.read(playingBackendProvider).lyricsLineAt(l, position);
      return SyncedLyrics(lines: l.synced, current: i, reveal: reveal);
    }
    final plain = l.plain?.trim();
    if (plain == null || plain.isEmpty) return message('No lyrics for this song');
    return SingleChildScrollView(
      padding: EdgeInsets.only(bottom: dp(120)),
      child: Text(plain, style: _inter(44, w: FontWeight.w700, color: SereneColors.ink80, height: 1.4)),
    );
  }
}

/// Time-synced lines in 180 px slots; the current line sits in the second
/// slot, turns amber, and the list glides (0.5 s power2.inOut). Tap a line to
/// jump there.
class SyncedLyrics extends ConsumerStatefulWidget {
  const SyncedLyrics({super.key, required this.lines, required this.current, this.reveal = 1});
  final List<LrcLine> lines;
  final int? current;
  final double reveal;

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
  Timer? _back;
  double _follow = 0, _min = 0, _max = 0;

  static const _backAfter = Duration(seconds: 3);

  @override
  void dispose() {
    _back?.cancel();
    _off.dispose();
    super.dispose();
  }

  void _settle(double to, {int ms = 500}) {
    if ((_off.value - to).abs() < 0.5) {
      _off.value = to;
      return;
    }
    _off.animateTo(to, duration: Duration(milliseconds: ms), curve: SereneMotion.power2InOut);
  }

  void _goBack() {
    _back?.cancel();
    _free = false;
    _settle(_follow, ms: 700);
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
        final tp = TextPainter(text: TextSpan(text: line.text, style: style), textDirection: TextDirection.ltr)..layout(maxWidth: c.maxWidth);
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
        },
        onVerticalDragUpdate: (d) => _off.value = (_off.value + d.delta.dy).clamp(_min - dp(60), _max + dp(60)),
        onVerticalDragEnd: (d) {
          _dragging = false;
          final v = _off.value;
          if (v < _min || v > _max) {
            _off.animateTo(v.clamp(_min, _max), duration: const Duration(milliseconds: 300), curve: SereneMotion.expoOut);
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
                        backend.seek(Duration(milliseconds: widget.lines[i].startMs.toInt()));
                        // Jumping to a line hands the scroll back to the song.
                        _back?.cancel();
                        _free = false;
                      },
                      child: AnimatedScale(
                        scale: _pressed == i ? 0.97 : 1,
                        alignment: Alignment.centerLeft,
                        duration: Duration(milliseconds: _pressed == i ? 100 : 250),
                        curve: _pressed == i ? Curves.easeOut : SereneMotion.expoOut,
                        child: AnimatedDefaultTextStyle(
                          duration: const Duration(milliseconds: 300),
                          style: style.copyWith(color: i == cur ? SereneColors.amber : SereneColors.ink52),
                          child: Text(widget.lines[i].text.isEmpty ? '…' : widget.lines[i].text),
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

/// A large soft glow in the cover's light colour that drifts on a slow loop
/// (20 s) and breathes a little while the song plays. Paused, it holds still.
class _TintGlow extends StatefulWidget {
  const _TintGlow({required this.colour, required this.playing});
  final Color colour;
  final bool playing;

  @override
  State<_TintGlow> createState() => _TintGlowState();
}

class _TintGlowState extends State<_TintGlow> with SingleTickerProviderStateMixin {
  late final _loop = AnimationController(vsync: this, duration: const Duration(seconds: 20));

  @override
  void initState() {
    super.initState();
    if (widget.playing) _loop.repeat();
  }

  @override
  void didUpdateWidget(_TintGlow old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_loop.isAnimating) _loop.repeat();
    if (!widget.playing && _loop.isAnimating) _loop.stop();
  }

  @override
  void dispose() {
    _loop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _loop,
        builder: (context, _) {
          final a = _loop.value * 2 * math.pi;
          final strength = 0.13 + 0.05 * math.sin(2 * a);
          return DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0.35 * math.sin(a), -0.45 + 0.12 * math.sin(2 * a + 1)),
                radius: 0.85,
                colors: [widget.colour.withValues(alpha: strength), widget.colour.withValues(alpha: 0)],
              ),
            ),
          );
        },
      );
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
