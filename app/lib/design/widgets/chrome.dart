import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import '../../core/desktop/desktop.dart';
import '../desktop/pc_kit.dart';
import '../cover_colors.dart';
import '../covers.dart';
import '../fit.dart';
import '../glyph.dart';
import '../icons.dart';
import '../../core/themes/theme_package.dart' show ThemeCue;
import '../theme/effects.dart';
import '../theme/opening.dart';
import '../tokens.dart';
import 'basics.dart';
import 'buttons.dart';
import 'heart.dart';
import 'marquee.dart';
import 'play_pause.dart';
import 'pressable.dart';

/// Page header: the 64 px title with an optional 96 px round back button (24 px gap,
/// ink arrow: Settings pages) or a [leading] mark (the logo on Home: 16 px gap), and
/// trailing round buttons 20 px apart (Library: search + "+").
/// Pages below draw no back button of their own: the PC window has one that
/// stays in the same place.
class OwnBackHidden extends InheritedWidget {
  const OwnBackHidden({super.key, required super.child});
  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<OwnBackHidden>() != null;
  @override
  bool updateShouldNotify(OwnBackHidden oldWidget) => false;
}

class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.onBack, this.actions = const [], this.leading, this.subtitle, this.padding = const EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, 0)});
  final String title;

  /// Shows a round back button when set (Settings and sub-pages, which drop the nav).
  final VoidCallback? onBack;
  final List<Widget> actions;

  /// Replaces the back button, e.g. the logo on Home.
  final Widget? leading;
  final String? subtitle;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      return Padding(
        padding: padding.add(EdgeInsets.only(bottom: px(4))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Semantics(header: true, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.page)),
              if (subtitle != null) Padding(padding: EdgeInsets.only(top: px(3)), child: Text(subtitle!, style: PcType.meta)),
            ]),
          ),
          for (final a in actions) ...[SizedBox(width: px(4)), a],
        ]),
      );
    }
    final onBack = OwnBackHidden.of(context) ? null : this.onBack;
    // The back circle is drawn 40 real dp inside a 48 dp touch area (fix #21).
    final btn = SereneFit.realDp(context, SereneSizes.iconButton);
    final slop = onBack == null ? 0.0 : math.max(0.0, (SereneFit.minTapOf(context) - btn) / 2);
    final left = padding.resolve(Directionality.of(context)).left;
    return _HitSlop(
      slop: EdgeInsets.symmetric(vertical: slop),
      xLimit: left + btn + slop,
      minX: left,
      child: _body(context, slop, onBack),
    );
  }

  Widget _body(BuildContext context, double slop, VoidCallback? onBack) => Padding(
        padding: padding,
        child: Row(children: [
          if (onBack != null) ...[
            _HitSlop(slop: EdgeInsets.all(slop), child: IconCircleButton(icon: SereneIcons.back, iconColor: SereneColors.ink, onPressed: onBack, tooltip: 'Back')),
            SizedBox(width: SereneFit.realDp(context, 12)),
          ],
          if (leading != null) ...[leading!, SizedBox(width: SereneFit.realDp(context, 8))],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              // A name that does not fit scrolls (never "...", never shrunk).
              Semantics(header: true, child: SereneMarquee(title, longPressShowsFull: false, style: SereneType.title)),
              if (subtitle != null) Padding(padding: EdgeInsets.only(top: SereneFit.realDp(context, 4)), child: Text(subtitle!, style: SereneType.meta)),
            ]),
          ),
          for (final a in actions) ...[SizedBox(width: SereneFit.realDp(context, 8)), a],
        ]),
      );
}

/// Takes taps up to [slop] outside its own box and passes them to the child as if
/// they were on its edge. Layout, size and painting are the child's, unchanged.
/// With [xLimit], the extra area only counts left of that x.
class _HitSlop extends SingleChildRenderObjectWidget {
  const _HitSlop({required this.slop, this.xLimit, this.minX = 0, super.child});
  final EdgeInsets slop;
  final double? xLimit;

  /// With [xLimit]: taps left of this (the padding) count as on this x.
  final double minX;
  @override
  RenderObject createRenderObject(BuildContext context) => _RenderHitSlop(slop, xLimit, minX);
  @override
  void updateRenderObject(BuildContext context, _RenderHitSlop renderObject) {
    renderObject
      ..slop = slop
      ..xLimit = xLimit
      ..minX = minX;
  }
}

class _RenderHitSlop extends RenderProxyBox {
  _RenderHitSlop(this.slop, this.xLimit, this.minX);
  EdgeInsets slop;
  double? xLimit;
  double minX;

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    final inside = size.contains(position);
    if (!inside) {
      if (!slop.inflateRect(Offset.zero & size).contains(position)) return false;
      if (xLimit != null && position.dx > xLimit!) return false;
    }
    var p = inside
        ? position
        : Offset(position.dx.clamp(0.0, math.max(0.0, size.width - 0.01)), position.dy.clamp(0.0, math.max(0.0, size.height - 0.01)));
    if (xLimit != null && p.dx <= xLimit! && p.dx < minX && p.dx >= minX - slop.top) p = Offset(minX, p.dy);
    return hitTestChildren(result, position: p);
  }
}

/// Floating mini player, round 2: a pill at least 68 real dp high filled with the cover
/// tint, a 52 dp cover inside a progress ring, title 17 sp bold and artist 14 sp, and a
/// 52 dp ink play/pause disc.
///
/// With [glow] on (a Settings switch, off by default) and the music [playing], a
/// slow, soft glow in the cover's colours breathes round the pill (#36): a 4.5 s sine
/// at low alpha, painted under the pill in its own repaint boundary by a single
/// ticker, so the content is never rebuilt per frame. It eases to still over 1.2 s
/// when paused and is off with "remove animations".
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.title, required this.artist, this.image, this.gradient, this.cover, this._tint, this.progress = 0, this.playing = true, this.onTap, this.onPlayPause, this.heroTag, this.onArtistTap, this.glow = false, this.glowColors, this.liked, this.onLikedChanged, this.buffering = false});
  final String title;
  final String artist;

  /// Whether the song is liked. Only used when [onLikedChanged] is set.
  final bool? liked;

  /// When set, a [SereneHeartButton] (48 dp target) shows before the play button.
  final ValueChanged<bool>? onLikedChanged;

  /// The song is loading (#165): a soft highlight travels round the progress ring. With
  /// "remove animations" the ring is simply dimmed. One ticker, only while buffering.
  final bool buffering;

  /// When set, tapping the artist line calls this instead of [onTap].
  final VoidCallback? onArtistTap;
  final ImageProvider? image;
  final Gradient? gradient;
  final SereneCover? cover;

  /// Pill fill. For a cover tint use [SereneColors.miniTint].
  final Color? _tint;
  Color get tint => _tint ?? SereneColors.miniPlayerDefault;
  final double progress;
  final bool playing;
  final VoidCallback? onTap;
  final VoidCallback? onPlayPause;

  /// Hero tag for the cover, so it can fly into Now Playing.
  final Object? heroTag;

  /// The breathing edge glow (#36). Off by default.
  final bool glow;

  /// Colours for the glow. Null: the colours read from [image], else those of [cover],
  /// else the Low Tide amber.
  final SereneCoverColors? glowColors;
  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final ringSize = r(SereneSizes.miniCover + 8);
    Widget art = CoverArt(image: image, gradient: gradient, cover: cover, size: r(SereneSizes.miniCover));
    if (heroTag != null) art = Hero(tag: heroTag!, child: art);
    Widget artist0 = Text(artist, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: SereneType.meta);
    if (onArtistTap != null) artist0 = Semantics(button: true, onTap: onArtistTap, child: GestureDetector(behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: onArtistTap, child: artist0));
    final reduced = SereneMotion.reduced(context);
    // The title and artist change together (#143): the old pair fades out as the new one
    // fades in, on the enter curve (leaving at two thirds of the time). The title is a
    // marquee, so a long one scrolls (only one marquee scrolls in the whole app).
    final texts = Column(
      key: ValueKey('$title\u0000$artist'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SereneMarquee(title, longPressShowsFull: false, active: playing || buffering, style: SereneType.rowStrong.copyWith(height: _normal)),
        artist0,
      ],
    );
    final switcher = AnimatedSwitcher(
      duration: reduced ? Duration.zero : SereneMotion.short,
      reverseDuration: reduced ? Duration.zero : SereneMotion.leaveFor(SereneMotion.short),
      switchInCurve: SereneMotion.enter,
      switchOutCurve: SereneMotion.leave,
      layoutBuilder: (current, previous) => Stack(
        alignment: Alignment.centerLeft,
        fit: StackFit.passthrough,
        children: [...previous, ?current],
      ),
      child: texts,
    );
    final liked = this.liked ?? false;
    final discSize = r(SereneSizes.miniPlay);
    final pill = SerenePressable(
      onTap: onTap,
      pressedColor: SereneColors.fill,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: tint),
        duration: SereneMotion.colour,
        curve: SereneMotion.power2InOut,
        builder: (_, c, child) => Container(
          constraints: BoxConstraints(minHeight: r(SereneSizes.miniPlayer)),
          padding: EdgeInsets.fromLTRB(r(4), r(4), r(8), r(4)),
          decoration: BoxDecoration(color: c, borderRadius: SereneRadii.pill),
          child: child,
        ),
        child: Row(children: [
          _MiniRing(progress: progress, size: ringSize, stroke: r(3), buffering: buffering, child: art),
          SizedBox(width: r(12)),
          Expanded(child: onTap == null ? switcher : Semantics(hint: 'Open now playing', child: switcher)),
          SizedBox(width: r(8)),
          if (onLikedChanged != null) ...[
            SereneHeartButton(liked: liked, onChanged: onLikedChanged),
            SizedBox(width: r(4)),
          ],
          // The play/pause morph (not two swapped icons) on the 48 dp ink disc.
          SerenePressable(
            onTap: onPlayPause,
            touchMinWidth: SereneFit.minTapOf(context),
            touchMinHeight: SereneFit.minTapOf(context),
            semanticLabel: playing ? 'Pause' : 'Play',
            announceWhenDisabled: true,
            shape: const CircleBorder(),
            pressedColor: SereneColors.transparent,
            child: Container(
              width: discSize,
              height: discSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.strong),
              child: SerenePlayPauseIcon(playing: playing, size: discSize * 0.46, color: SereneColors.onStrong),
            ),
          ),
        ]),
      ),
    );
    if (!glow) return pill;
    return _MiniGlow(playing: playing, image: image, cover: cover, colors: glowColors, blur: r(14), spread: r(3), child: pill);
  }
}

/// The mini player's progress ring (#165). While [buffering] a soft highlight travels
/// round it (one ticker, a 1.4 s turn, stopped the moment buffering ends); with "remove
/// animations" the ring is just dimmed. The cover inside is never dimmed.
class _MiniRing extends StatefulWidget {
  const _MiniRing({required this.progress, required this.size, required this.stroke, required this.buffering, required this.child});
  final double progress;
  final double size;
  final double stroke;
  final bool buffering;
  final Widget child;
  @override
  State<_MiniRing> createState() => _MiniRingState();
}

class _MiniRingState extends State<_MiniRing> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  bool _reduced = false;

  bool get _runs => widget.buffering && !_reduced;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = SereneMotion.reduced(context);
    _sync();
  }

  @override
  void didUpdateWidget(_MiniRing old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (_runs) {
      if (!_c.isAnimating) _c.repeat();
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget ring = ProgressRing(progress: widget.progress, size: widget.size, stroke: widget.stroke, trackColor: SereneColors.ringTrack);
    if (widget.buffering && _reduced) ring = Opacity(key: const Key('miniRingDimmed'), opacity: 0.45, child: ring);
    return Semantics(
      label: widget.buffering ? 'Loading' : null,
      child: SizedBox.square(
        dimension: widget.size,
        child: Stack(alignment: Alignment.center, children: [
          ring,
          if (_runs)
            Positioned.fill(
              child: IgnorePointer(
                child: ExcludeSemantics(
                  child: CustomPaint(key: const Key('miniRingHighlight'), painter: _RingHighlightPainter(_c, widget.stroke)),
                ),
              ),
            ),
          widget.child,
        ]),
      ),
    );
  }
}

/// A soft highlight on the ring: three arcs of falling length and rising strength share a
/// head, so the light fades out behind it.
class _RingHighlightPainter extends CustomPainter {
  _RingHighlightPainter(this.t, this.stroke) : super(repaint: t);
  final Animation<double> t;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset(stroke / 2, stroke / 2) & Size(size.width - stroke, size.height - stroke);
    final head = -math.pi / 2 + t.value * 2 * math.pi;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    // (length in degrees, alpha): widest and faintest first.
    for (final (deg, a) in const [(80.0, 0.22), (48.0, 0.38), (20.0, 0.65)]) {
      final len = deg * math.pi / 180;
      canvas.drawArc(rect, head - len, len, false, paint..color = SereneColors.ink.withValues(alpha: a));
    }
  }

  @override
  bool shouldRepaint(_RingHighlightPainter o) => o.stroke != stroke;
}

/// Whether the mini player's glow animates: the switch is on, music is playing and the
/// phone's "remove animations" is off (#36).
@visibleForTesting
bool miniGlowRuns({required bool glow, required bool playing, required bool reduced}) => glow && playing && !reduced;

/// Round of the breathing, in seconds.
const double _glowPeriod = 4.5;

/// How long the glow takes to ease in or out, in seconds.
const double _glowEase = 1.2;

/// The glow's clock: a phase (0..1 over one breath) and a level (0..1, eased in and
/// out). Painters listen to it; nothing rebuilds.
class _GlowClock extends ChangeNotifier {
  double phase = 0;
  double level = 0;

  /// 0..1 breath: a sine, eased by the level so it fades to nothing.
  double get breath => 0.5 + 0.5 * math.sin(phase * math.pi * 2);
  double get alpha => ui.lerpDouble(0.10, 0.30, breath)! * Curves.easeInOut.transform(level.clamp(0.0, 1.0));

  int _shown = -1;

  /// Paints again only when the glow is a shade lighter or darker: the blur is the
  /// dearest thing on Home, and most frames would draw the same one.
  void changed() {
    final shade = (alpha * 255).round();
    if (shade == _shown) return;
    _shown = shade;
    notifyListeners();
  }
}

class _MiniGlow extends StatefulWidget {
  const _MiniGlow({required this.playing, required this.image, required this.cover, required this.colors, required this.blur, required this.spread, required this.child});
  final bool playing;
  final ImageProvider? image;
  final SereneCover? cover;
  final SereneCoverColors? colors;
  final double blur;
  final double spread;
  final Widget child;
  @override
  State<_MiniGlow> createState() => _MiniGlowState();
}

class _MiniGlowState extends State<_MiniGlow> with SingleTickerProviderStateMixin {
  final _clock = _GlowClock();
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;
  bool _reduced = false;
  SereneCoverColors? _read;
  ImageProvider? _reading;

  bool get _active => miniGlowRuns(glow: true, playing: widget.playing, reduced: _reduced);

  @override
  void initState() {
    super.initState();
    _readColors();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduced = SereneMotion.reduced(context);
    _sync();
  }

  @override
  void didUpdateWidget(_MiniGlow old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) _readColors();
    _sync();
  }

  void _readColors() {
    final img = widget.image;
    _read = img == null ? null : sereneCoverColorsCached(img);
    _reading = img;
    if (img == null || _read != null) return;
    sereneCoverColors(img).then((c) {
      if (mounted && identical(_reading, img)) setState(() => _read = c);
    });
  }

  // Starts the ticker when the glow should breathe or is still easing out.
  void _sync() {
    if (_reduced) {
      // "Remove animations": off at once, no easing out.
      _ticker.stop();
      _clock.level = 0;
      return;
    }
    if ((_active || _clock.level > 0) && !_ticker.isActive) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  void _tick(Duration elapsed) {
    final dt = (elapsed - _last).inMicroseconds / Duration.microsecondsPerSecond;
    _last = elapsed;
    _clock.phase = (_clock.phase + dt / _glowPeriod) % 1;
    final step = dt / _glowEase;
    _clock.level = _active ? math.min(1.0, _clock.level + step) : math.max(0.0, _clock.level - step);
    _clock.changed();
    if (!_active && _clock.level == 0) _ticker.stop();
  }

  @override
  void dispose() {
    _ticker.dispose();
    _clock.dispose();
    super.dispose();
  }

  SereneCoverColors get _colors {
    final c = widget.cover;
    return widget.colors ?? _read ?? (c == null ? SereneCoverColors.fallback : SereneCoverColors(tint: c.tint, accent: c.accent, accent2: c.accent2));
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion: no glow at all, and nothing extra in the tree.
    if (_reduced) return widget.child;
    final c = _colors;
    return Stack(clipBehavior: Clip.none, children: [
      Positioned.fill(
        child: IgnorePointer(
          child: RepaintBoundary(
            child: CustomPaint(painter: _GlowPainter(_clock, c.accent, c.accent2, widget.blur, widget.spread)),
          ),
        ),
      ),
      widget.child,
    ]);
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.clock, this.a, this.b, this.blur, this.spread) : super(repaint: clock);
  final _GlowClock clock;
  final Color a, b;
  final double blur, spread;

  @override
  void paint(Canvas canvas, Size size) {
    final alpha = clock.alpha;
    if (alpha <= 0 || size.isEmpty) return;
    final colour = Color.lerp(a, b, clock.breath)!;
    final rrect = RRect.fromRectAndRadius((Offset.zero & size).inflate(spread), Radius.circular(size.height / 2 + spread));
    canvas.drawRRect(rrect, Paint()
      ..color = colour.withValues(alpha: alpha)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, blur / 2));
  }

  @override
  bool shouldRepaint(_GlowPainter o) => o.a != a || o.b != b || o.blur != blur || o.spread != spread;
}

/// CSS "normal" line height for Inter (hhea ascender + descender).
const double _normal = 1.21;

class NavItem {
  const NavItem(this.icon, this.label);

  /// A [SereneIconData] (an old Material IconData still works).
  final Object icon;
  final String label;
}

/// Floating nav, round 2: a 68 real dp surface pill; four tabs with a 28 dp icon over a
/// 12 sp label in ink3.
/// The active tab is ink on an ink 12% pill that slides to the tapped tab.
class SereneNavBar extends StatelessWidget {
  const SereneNavBar({
    super.key,
    required this.index,
    required this.onChanged,
    this.items = const [
      NavItem(SereneIcons.home, 'Home'),
      NavItem(SereneIcons.search, 'Search'),
      NavItem(SereneIcons.library, 'Library'),
      NavItem(SereneIcons.profile, 'Profile'),
    ],
  });
  final int index;
  final ValueChanged<int> onChanged;
  final List<NavItem> items;
  @override
  Widget build(BuildContext context) {
    return Container(
      // Fixed enough for the Stack of tabs, but grows with the text scale (label line).
      height: SereneFit.realDp(context, SereneSizes.nav) + (MediaQuery.textScalerOf(context).scale(SereneType.navLabel.fontSize!) - SereneType.navLabel.fontSize!).clamp(0.0, 100.0) * 1.3,
      padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 8), vertical: SereneFit.realDp(context, 6)),
      decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
      child: LayoutBuilder(builder: (_, c) {
        final w = c.maxWidth / items.length;
        return Stack(children: [
          AnimatedPositioned(
            duration: SereneMotion.arriveShort,
            curve: SereneMotion.expoOut,
            left: w * index,
            width: w,
            top: 0,
            bottom: 0,
            child: Container(decoration: BoxDecoration(color: SereneColors.fillStrong, borderRadius: SereneRadii.pill)),
          ),
          Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                // One node per tab: a button named by its label, "selected" on the active one.
                child: SerenePressable(
                  semanticLabel: items[i].label,
                  selected: i == index,
                  pressedColor: SereneColors.transparent,
                  onTap: () {
                    ThemeEffects.instance.came(ThemeCue.tab);
                    onChanged(i);
                  },
                  child: TweenAnimationBuilder<Color?>(
                    tween: ColorTween(end: i == index ? SereneColors.ink : SereneColors.ink3),
                    duration: SereneMotion.arriveShort,
                    curve: SereneMotion.expoOut,
                    builder: (_, col, _) => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      _navIcon(context, items[i].icon, col!, i == index),
                      SereneFitLabel(items[i].label, style: SereneType.navLabel.copyWith(color: col)),
                    ]),
                  ),
                ),
              ),
          ]),
        ]);
      }),
    );
  }

  /// The active tab's icon is the weight-600 Lucide twin; the two cross-fade over 150 ms
  /// (instant with "remove animations"). Icons with no heavier twin just stay as they are.
  static Widget _navIcon(BuildContext context, Object icon, Color c, bool active) {
    final d = SereneFit.realDp(context, SereneSizes.navIcon);
    if (icon is! SereneIconData || icon.lucideBold == null) {
      return ExcludeSemantics(child: SizedBox.square(dimension: d, child: Center(child: sereneGlyph(icon, size: d, color: c))));
    }
    final data = icon;
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: d,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: active ? 1 : 0),
          duration: SereneMotion.reduced(context) ? Duration.zero : const Duration(milliseconds: 150),
          builder: (_, t, _) => Stack(alignment: Alignment.center, children: [
            Opacity(opacity: 1 - t, child: SereneIcon(data, size: d, color: c)),
            Opacity(opacity: t, child: SereneIcon(data, size: d, color: c, bold: true)),
          ]),
        ),
      ),
    );
  }
}

/// Screen frame (tokens.css `.phone` / `.screen`): ground with the cover tint fading
/// from the top, the body, and the floating chrome drawn over it like the mockup: the
/// mini player's top at 1560 and the nav's at 1720 of 1920 (40 px from the sides, the
/// nav 50 px off the bottom). With chrome the body stops 220 px above the bottom, so
/// the last rows scroll under the mini player; lists should end with
/// `SereneScaffold.chromeRoom` of padding. Settings pages pass neither.
class SereneScaffold extends StatelessWidget {
  const SereneScaffold({super.key, required this.body, this.tint, this.miniPlayer, this.nav, this.calm = false});
  final Widget body;

  /// Cover tint; null means plain ground.
  final Color? tint;
  final Widget? miniPlayer;
  final Widget? nav;

  /// Calm mode: tint fills the whole screen.
  final bool calm;

  /// Bottom padding a list inside the body needs so its last row clears the mini
  /// player (80 real dp on the 360 dp test phone).
  static const chromeRoom = 80 / SereneSizes.testScale;

  @override
  Widget build(BuildContext context) {
    // On a PC the window draws the frame; this is only the page.
    if (isDesktop) return Material(color: PcOnWash.ground(context), child: body);
    final mq = MediaQuery.of(context);
    final hasChrome = miniPlayer != null || nav != null;
    // On a phone with a gesture or button bar keep the nav clear of it.
    final navGap = mq.viewPadding.bottom + dp(12) > SereneSpace.navBottom ? mq.viewPadding.bottom + dp(12) : SereneSpace.navBottom;
    final navH = SereneFit.realDp(context, SereneSizes.nav);
    final miniH = SereneFit.realDp(context, SereneSizes.miniPlayer);
    final chromeGap = SereneFit.realDp(context, 8);
    final navTop = nav == null ? null : navGap + navH;
    final content = Stack(children: [
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        bottom: hasChrome ? navGap + navH + SereneFit.realDp(context, 4) : 0,
        child: SafeArea(bottom: !hasChrome, child: body),
      ),
      if (miniPlayer != null)
        Positioned(left: SereneSpace.floatSide, right: SereneSpace.floatSide, bottom: (navTop ?? navGap) + (nav == null ? 0 : chromeGap), child: OpeningPart(0.85, child: miniPlayer!)),
      if (nav != null) Positioned(left: SereneSpace.floatSide, right: SereneSpace.floatSide, bottom: navGap, child: OpeningPart(1, child: nav!)),
    ]);
    final t = tint;
    // How far the floating chrome reaches up, so message pop-ups sit above it.
    final miniTop = miniPlayer == null ? 0.0 : (navTop ?? navGap) + (nav == null ? 0 : chromeGap) + miniH;
    final chromeTop = hasChrome ? (miniTop > (navTop ?? 0) ? miniTop : navTop!) : 0.0;
    // The body keeps the page's own MediaQuery (extendBody below would add the bar).
    final page = MediaQuery(data: mq, child: content);
    return Scaffold(
      backgroundColor: SereneColors.ground,
      // An empty, see-through bottom bar as tall as the chrome: Flutter floats every
      // SnackBar (showSereneMessage or a plain one) above it, so pop-ups never cover
      // the mini player or nav. extendBody lets the page run behind it as before.
      extendBody: true,
      bottomNavigationBar: hasChrome ? IgnorePointer(child: SizedBox(height: chromeTop)) : null,
      // Null tint means plain ground: skip the colour tween entirely.
      body: t == null
          ? page
          : TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: t),
              duration: SereneMotion.colour,
              curve: SereneMotion.power2InOut,
              builder: (_, c, child) => DecoratedBox(
                decoration: BoxDecoration(gradient: c == null ? null : (calm ? SereneColors.tintBg(c) : SereneColors.tintTop(c)), color: SereneColors.ground),
                child: child,
              ),
              child: page,
            ),
    );
  }
}
