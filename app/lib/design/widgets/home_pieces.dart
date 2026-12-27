// Home pieces (fix round 2, Home polish): a cover-tinted backdrop, a stronger
// "Made for you" hero, a compact "Jump back in" grid and a small fade-and-rise
// helper. Everything is sized with dp() and uses tokens only. Self-contained: it
// does not use ambience.dart.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../cover_colors.dart';
import '../covers.dart';
import '../fit.dart';
import '../tokens.dart';
import 'basics.dart';
import 'buttons.dart';
import 'media.dart';
import 'pressable.dart';
import 'package:serene_music/core/themes/theme_now.dart';
import 'package:serene_music/design/theme/theme_art.dart';

Widget _heroTag(Object? tag, Widget child) => tag == null ? child : Hero(tag: tag, child: child);

/// Stand-in gradient from a list of colours (what Browse hands in): top-left to bottom-right.
Gradient? _gradientOf(List<Color>? colors) => colors == null || colors.length < 2 ? null : LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: colors);

/// Card tint for a stand-in gradient: its first colour pulled towards the ground.
Color? _tintOf(Color? tint, List<Color>? colors) => tint ?? (colors == null || colors.isEmpty ? null : Color.lerp(colors.first, SereneColors.ground, 0.4));

/// Custom artwork (Browse's mosaic) in place of a [CoverArt]: the same [size] square,
/// clipped to the same circle with the same hairline ring, plus the amber playing
/// [ring] when given. Nothing is read from an image.
class _ArtCover extends StatelessWidget {
  const _ArtCover({required this.art, required this.size, this.ring});
  final Widget art;
  final double size;
  final double? ring;

  @override
  Widget build(BuildContext context) {
    Widget w = ClipOval(
      child: SizedBox(
        width: size,
        height: size,
        child: Stack(fit: StackFit.expand, children: [
          art,
          DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(shape: BoxShape.circle, border: Border.fromBorderSide(BorderSide(color: SereneColors.fill))),
          ),
        ]),
      ),
    );
    if (ring != null) {
      w = DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: SereneColors.on, spreadRadius: ring!)]), child: w);
    }
    return SizedBox(width: size, height: size, child: w);
  }
}

bool _reduceMotion(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

// ---------------------------------------------------------------------------
// Cover colours for the backdrop and the hero.

/// Works out the colours a piece is tinted with, first match wins: explicit
/// [colors], an explicit [tint], the colours read from [image] (async, via [sereneCoverColors]; the
/// fallback shows until they arrive), the painted [cover]'s own tint, or Low Tide.
class _CoverTint extends StatefulWidget {
  const _CoverTint({this.tint, this.colors, this.image, this.cover, required this.builder});
  final Color? tint;
  final SereneCoverColors? colors;
  final ImageProvider? image;
  final SereneCover? cover;
  final Widget Function(BuildContext context, SereneCoverColors colors) builder;

  @override
  State<_CoverTint> createState() => _CoverTintState();
}

class _CoverTintState extends State<_CoverTint> {
  SereneCoverColors? _fromImage;
  Object? _asked;

  @override
  void initState() {
    super.initState();
    _ask();
  }

  @override
  void didUpdateWidget(_CoverTint old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image || old.tint != widget.tint || old.colors != widget.colors) {
      _fromImage = null;
      _ask();
    }
  }

  void _ask() {
    final image = widget.image;
    if (widget.tint != null || widget.colors != null || image == null) return;
    _asked = image;
    sereneCoverColors(image).then((c) {
      if (mounted && identical(_asked, image)) setState(() => _fromImage = c);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cover = widget.cover;
    final SereneCoverColors colors;
    if (widget.colors != null) {
      colors = widget.colors!;
    } else if (widget.tint != null) {
      colors = SereneCoverColors(
        tint: widget.tint!,
        accent: cover?.accent ?? Color.lerp(widget.tint, SereneColors.ink, 0.45)!,
        accent2: cover?.accent2 ?? SereneColors.amberLight,
      );
    } else if (_fromImage != null) {
      colors = _fromImage!;
    } else if (cover != null) {
      colors = SereneCoverColors(tint: cover.tint, accent: cover.accent, accent2: cover.accent2);
    } else {
      colors = SereneCoverColors.fallback;
    }
    return widget.builder(context, colors);
  }
}

// ---------------------------------------------------------------------------
// 1. Backdrop

/// Cover-tinted depth for the top of Home: a tall, soft fade from the cover's tint
/// into the ground, with a faint vignette at the sides so the colour sits in the
/// middle of the screen. The tint comes from [tint], or the colours read from
/// [image], or [cover]; when it changes the old colour fades into the new one
/// ([SereneMotion.colour], power2.inOut). It never takes touches.
///
/// Wrap the header and the hero in it ([child]); the fade is [height] tall from the
/// top of the child. With no child it is just a [height] tall strip.
class HomeBackdrop extends StatelessWidget {
  const HomeBackdrop({super.key, this.tint, this.colors, this.image, this.cover, this.height = 760 / 2.7, this.child});

  /// Explicit tint (wins over [image] and [cover]).
  final Color? tint;

  /// Ready-made cover colours (win over everything else).
  final SereneCoverColors? colors;

  /// The first or hero cover's art: the tint is read from it on the device.
  final ImageProvider? image;
  final SereneCover? cover;

  static const double _bleed = 100 / 2.7;

  /// How far down the fade reaches.
  final double height;
  final Widget? child;

  @override
  Widget build(BuildContext context) => _CoverTint(
        tint: tint,
        colors: colors,
        image: image,
        cover: cover,
        builder: (context, colors) {
          final scene = ThemeNow.instance.scene;
          final fade = scene != null ? ThemeTopScene(scene) : ExcludeSemantics(
            child: IgnorePointer(
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: colors.tint),
              duration: SereneMotion.colour,
              curve: SereneMotion.power2InOut,
              builder: (_, c, _) => CustomPaint(painter: _BackdropPainter(c ?? colors.tint, child == null ? 0 : _bleed), size: Size.infinite),
            ),
            ),
          );
          if (child == null) return SizedBox(height: height, width: double.infinity, child: fade);
          // The fade starts a little above the child and rises from clear, so there is
          // no edge where it meets the screen's own tint.
          return Stack(clipBehavior: Clip.none, children: [
            Positioned(left: 0, right: 0, top: -_bleed, height: height + _bleed, child: fade),
            child!,
          ]);
        },
      );
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter(this.tint, this.bleed);
  final Color tint;
  final double bleed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final box = Offset.zero & size;
    // Same stops as the full-screen tint fade, ending in clear ground so it blends
    // with whatever sits under it.
    final f = (bleed / size.height).clamp(0.0, 0.5);
    final top = Color.lerp(tint, SereneColors.ink, 0.04)!;
    final mid = Color.lerp(tint, SereneColors.ground, 0.45)!;
    canvas.drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.linear(box.topCenter, box.bottomCenter, [top.withValues(alpha: 0), top, mid, SereneColors.ground.withValues(alpha: 0)], [0, f, f + (1 - f) * 0.5, 1]),
    );
    // Vignette: the sides fall away to ground, so the colour pools in the middle.
    canvas.drawRect(
      box,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(size.width / 2, 0),
          size.width * 0.95,
          [SereneColors.ground.withValues(alpha: 0), SereneColors.ground.withValues(alpha: 0.38)],
          const [0.45, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => old.tint != tint || old.bleed != bleed;
}

// ---------------------------------------------------------------------------
// 2. Hero

/// "Made for you" hero: a wide pill card filled with the cover's tint, a large
/// round cover at its left end (the cover's centre is the pill's end-cap centre),
/// a small label, the title, a 1-line subtitle (the artists, ellipsised) and a round play
/// button. Tap the card for [onTap], the play disc for [onPlay]. [heroTag] flies the
/// cover into the next page, like the other tiles.
///
/// The soft light behind the cover breathes (slowly, three breaths, then rests);
/// it holds still when [breathe] is false or the phone asks for no animation.
class MadeForYouHero extends StatefulWidget {
  const MadeForYouHero({
    super.key,
    required this.title,
    this.subtitle,
    this.label = 'Made for you',
    this.tint,
    this.colors,
    this.image,
    this.cover,
    this.gradient,
    this.art,
    this.padding = const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
    this.playing = false,
    this.onTap,
    this.onPlay,
    this.heroTag,
    this.breathe = true,
  });

  final String title;

  /// The artists; one line, cut with an ellipsis (a second line would be clipped).
  final String? subtitle;

  /// Small line above the title, e.g. "Made for you · updated today". Null hides it.
  final String? label;

  /// Card fill base; null reads it from [image] or [cover] (the cover's dark tone).
  final Color? tint;
  final SereneCoverColors? colors;
  final ImageProvider? image;
  final SereneCover? cover;
  final Gradient? gradient;

  /// Custom artwork (e.g. a playlist mosaic). When set it replaces the image, cover and
  /// gradient: same size and circle as the cover; the tint then comes from [colors] or [tint].
  final Widget? art;

  /// Space round the card (the carousel uses a small one so the next card peeks in).
  final EdgeInsetsGeometry padding;

  /// Shows a pause glyph on the disc.
  final bool playing;
  final VoidCallback? onTap;
  final VoidCallback? onPlay;
  final Object? heroTag;
  final bool breathe;

  static TextStyle get _title => SereneType.title.px(52).copyWith(height: 1.15, letterSpacing: dp(52) * -0.01);
  static TextStyle get _label => SereneType.caption.copyWith(color: SereneColors.ink70);
  static TextStyle get _sub => SereneType.meta.copyWith(color: SereneColors.ink70);

  @override
  State<MadeForYouHero> createState() => _MadeForYouHeroState();
}

class _MadeForYouHeroState extends State<MadeForYouHero> with SingleTickerProviderStateMixin {
  // Three slow breaths (4.2 s each), then it rests: gentle, and it never keeps a
  // screen awake or stops a test from settling.
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 4200));
  static const _breaths = 3;
  int _done = 0;
  bool _started = false;

  void _loop(AnimationStatus s) {
    if (s == AnimationStatus.completed) {
      _c.reverse();
    } else if (s == AnimationStatus.dismissed && ++_done < _breaths) {
      _c.forward();
    }
  }

  @override
  void initState() {
    super.initState();
    _c.addStatusListener(_loop);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!widget.breathe || _reduceMotion(context)) {
      _c.stop();
      _c.value = 0.5;
      _started = false;
    } else if (!_started) {
      _started = true;
      _c.value = 0;
      _done = 0;
      _c.forward();
    }
  }

  @override
  void didUpdateWidget(MadeForYouHero old) {
    super.didUpdateWidget(old);
    if (old.breathe != widget.breathe) didChangeDependencies();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  // About 160 real dp high (was 200), the cover and spacing scaled by the same 0.8.
  static final double _h = dp(480);
  static final double _cover = dp(336);

  @override
  Widget build(BuildContext context) {
    final minTap = SereneFit.minTapOf(context);
    final disc = SereneFit.realDp(context, SereneSizes.playDisc);
    // A fixed-size card: its text stops growing at 1.2x.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.2,
      child: _CoverTint(
      tint: widget.tint,
      colors: widget.colors,
      image: widget.art != null ? null : widget.image,
      cover: widget.cover,
      builder: (context, colors) {
        final fill = SereneColors.miniTint(colors.tint);
        final far = Color.lerp(colors.tint, SereneColors.ground, 0.55)!;
        return SerenePressable(
          onTap: widget.onTap,
          pressedColor: SereneColors.transparent,
          child: Padding(
            padding: widget.padding,
            child: TweenAnimationBuilder<Color?>(
              tween: ColorTween(end: fill),
              duration: SereneMotion.colour,
              curve: SereneMotion.power2InOut,
              builder: (context, c, _) => Container(
                height: _h,
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(_h / 2),
                  gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c ?? fill, Color.lerp(c ?? fill, far, 0.7)!]),
                ),
                child: Stack(children: [
                  // The light behind the cover.
                  Positioned(
                    left: dp(48) + _cover / 2 - dp(264),
                    top: _h / 2 - dp(264),
                    width: dp(528),
                    height: dp(528),
                    child: ExcludeSemantics(
                      child: IgnorePointer(
                      child: AnimatedBuilder(
                        animation: _c,
                        builder: (_, _) {
                          final k = Curves.easeInOut.transform(_c.value);
                          return DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: RadialGradient(colors: [colors.accent.withValues(alpha: 0.10 + 0.14 * k), colors.accent.withValues(alpha: 0)]),
                            ),
                          );
                        },
                      ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: dp(48),
                    top: (_h - _cover) / 2,
                    child: ExcludeSemantics(
                      child: DecoratedBox(
                        decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.coverSmall),
                        child: _heroTag(
                          widget.heroTag,
                          widget.art != null ? _ArtCover(art: widget.art!, size: _cover) : CoverArt(image: widget.image, gradient: widget.gradient, cover: widget.cover, size: _cover),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: dp(48) + _cover + dp(30),
                    right: dp(48),
                    top: dp(76), // clear of the rounded end cap
                    bottom: dp(32),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (widget.label != null) ...[
                        Text(widget.label!, maxLines: 1, overflow: TextOverflow.ellipsis, style: MadeForYouHero._label),
                        SizedBox(height: dp(8)),
                      ],
                      Text(widget.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: MadeForYouHero._title),
                      if (widget.subtitle != null) ...[
                        SizedBox(height: dp(8)),
                        Text(widget.subtitle!, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: MadeForYouHero._sub),
                      ],
                      const Spacer(),
                      // The disc is 48 real dp; its tap area is at least 48.
                      SerenePressable(
                        shape: const CircleBorder(),
                        pressedColor: SereneColors.transparent,
                        semanticLabel: widget.playing ? 'Pause' : 'Play',
                        announceWhenDisabled: true,
                        onTap: widget.onPlay,
                        child: SizedBox(
                          width: minTap > disc ? minTap : disc,
                          height: minTap > disc ? minTap : disc,
                          child: Center(child: PlayDisc(playing: widget.playing, size: disc)),
                        ),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
        );
      },
    ),
    );
  }
}

/// One card of [MadeForYouCarousel]. Same fields as [MadeForYouHero].
class MadeForYouItem {
  const MadeForYouItem({required this.title, this.subtitle, this.label = 'Made for you', this.tint, this.colors, this.image, this.cover, this.onTap, this.onPlay, this.playing = false, this.heroTag, this.gradient, this.art});
  final String title;
  final String? subtitle;
  final String? label;

  /// Custom artwork replacing the image, cover and gradient (see [MadeForYouHero.art]).
  final Widget? art;

  /// Stand-in cover colours (top-left to bottom-right) when there is no image or painted cover.
  final List<Color>? gradient;
  final Color? tint;
  final SereneCoverColors? colors;
  final ImageProvider? image;
  final SereneCover? cover;
  final VoidCallback? onTap;
  final VoidCallback? onPlay;
  final bool playing;
  final Object? heroTag;
}

/// Swipeable row of [MadeForYouHero] cards: each takes its tint from its own cover,
/// the next card peeks in at the right (viewport 0.88), and small dots show where you
/// are (ink for this card, ink 38% for the rest). [onPageChanged] fires as the page
/// settles on a new card, so Home can retint its [HomeBackdrop] (which crossfades).
class MadeForYouCarousel extends StatefulWidget {
  const MadeForYouCarousel({super.key, required this.items, this.onPageChanged, this.initialPage = 0, this.controller, this.viewportFraction = 0.88, this.breathe = true});
  final List<MadeForYouItem> items;
  final ValueChanged<int>? onPageChanged;
  final int initialPage;

  /// Optional, to jump pages from outside. Make it with the same [viewportFraction].
  final PageController? controller;
  final double viewportFraction;
  final bool breathe;

  @override
  State<MadeForYouCarousel> createState() => _MadeForYouCarouselState();
}

class _MadeForYouCarouselState extends State<MadeForYouCarousel> {
  late final PageController _own = PageController(initialPage: widget.initialPage, viewportFraction: widget.viewportFraction);
  late int _page = widget.initialPage;
  PageController get _pc => widget.controller ?? _own;

  @override
  void dispose() {
    _own.dispose();
    super.dispose();
  }

  void _changed(int i) {
    setState(() => _page = i);
    widget.onPageChanged?.call(i);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SizedBox(
        height: dp(480),
        child: PageView.builder(
          controller: _pc,
          itemCount: items.length,
          onPageChanged: _changed,
          itemBuilder: (_, i) {
            final m = items[i];
            return MadeForYouHero(
              title: m.title,
              subtitle: m.subtitle,
              label: m.label,
              tint: _tintOf(m.tint, (m.image == null && m.cover == null) || m.art != null ? m.gradient : null),
              colors: m.colors,
              gradient: _gradientOf(m.gradient),
              art: m.art,
              image: m.image,
              cover: m.cover,
              playing: m.playing,
              onTap: m.onTap,
              onPlay: m.onPlay,
              heroTag: m.heroTag,
              breathe: widget.breathe && i == _page,
              padding: EdgeInsets.symmetric(horizontal: dp(12)),
            );
          },
        ),
      ),
      if (items.length > 1) ...[
        SizedBox(height: dp(24)),
        Semantics(
          label: 'Page ${_page + 1} of ${items.length}',
          excludeSemantics: true,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            for (var i = 0; i < items.length; i++)
              AnimatedContainer(
                duration: SereneMotion.quick,
                margin: EdgeInsets.symmetric(horizontal: dp(5)),
                width: i == _page ? dp(30) : dp(12),
                height: dp(12),
                decoration: BoxDecoration(borderRadius: SereneRadii.pill, color: i == _page ? SereneColors.ink : SereneColors.ink3),
              ),
          ]),
        ),
      ],
    ]);
  }
}

// ---------------------------------------------------------------------------
// 3. Jump back in

/// One tile of [JumpBackInGrid].
class JumpBackInItem {
  const JumpBackInItem({required this.title, this.subtitle, this.image, this.cover, this.onTap, this.playing = false, this.heroTag, this.gradient, this.art});
  final String title;
  final String? subtitle;

  /// Custom artwork (e.g. a playlist mosaic) replacing the image, cover and gradient:
  /// same size, circle and playing ring as the cover.
  final Widget? art;
  final ImageProvider? image;
  final SereneCover? cover;

  /// Stand-in cover colours (top-left to bottom-right) when there is no image or painted cover.
  final List<Color>? gradient;
  final VoidCallback? onTap;

  /// Amber ring round the cover, amber title and the moving bars: this is playing now.
  final bool playing;
  final Object? heroTag;
}

/// "Jump back in": 2 columns of compact pill tiles (a small round cover, the title on
/// one line, an optional second line), 30 px between columns and 20 px between rows,
/// like the offline "Ready offline" grid. Shows at most [maxItems] (default 8).
/// Round 2: tiles are 64 real dp tall with a 52 dp cover, 8 dp apart.
class JumpBackInGrid extends StatelessWidget {
  const JumpBackInGrid({super.key, required this.items, this.maxItems = 8, this.animateIndicator = true, this.padding = const EdgeInsets.symmetric(horizontal: SereneSpace.gutter)});
  final List<JumpBackInItem> items;
  final int maxItems;

  /// Moves the bars of the playing tile. Off (or with disableAnimations) they sit still.
  final bool animateIndicator;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final shown = items.take(maxItems).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final animate = animateIndicator && !_reduceMotion(context);
    final rows = <Widget>[];
    for (var i = 0; i < shown.length; i += 2) {
      if (i > 0) rows.add(SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)));
      final a = shown[i];
      final b = i + 1 < shown.length ? shown[i + 1] : null;
      rows.add(Row(children: [
        Expanded(child: _JumpTile(a, animate: animate)),
        SizedBox(width: SereneFit.realDp(context, SereneSizes.gapInside)),
        Expanded(child: b == null ? const SizedBox.shrink() : _JumpTile(b, animate: animate)),
      ]));
    }
    return Padding(padding: padding, child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows));
  }
}

class _JumpTile extends StatelessWidget {
  const _JumpTile(this.item, {required this.animate});
  final JumpBackInItem item;
  final bool animate;

  static TextStyle get _title => SereneType.rowStrong.px(46).copyWith(height: 1.2);

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final h = r(56);
    final cover = r(44);
    final playing = item.playing;
    final titleColor = playing ? SereneColors.on : SereneColors.ink;
    return PressableSurface(
      onTap: item.onTap,
      button: true,
      color: SereneColors.surface,
      minHeight: h,
      padding: EdgeInsets.fromLTRB(r(6), r(6), r(12), r(6)),
      child: Row(children: [
        ExcludeSemantics(child: _heroTag(
          item.heroTag,
          item.art != null
              ? _ArtCover(art: item.art!, size: cover, ring: playing ? dp(3) : null)
              : CoverArt(image: item.image, cover: item.cover, gradient: _gradientOf(item.gradient), size: cover, ring: playing ? dp(3) : null),
        )),
        SizedBox(width: r(10)),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(item.title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _title.copyWith(color: titleColor)),
            if (item.subtitle != null) ...[
              SizedBox(height: dp(2)),
              SubtitleLine(item.subtitle!, style: SereneType.caption),
            ],
          ]),
        ),
        if (playing) ...[SizedBox(width: r(6)), Semantics(label: 'Now playing', excludeSemantics: true, child: NowPlayingBars(animate: animate, size: r(20)))],
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// 4. Motion

/// Fades [child] in while it rises [rise] dp, once, the first time it is shown, after
/// [delay]. With disableAnimations it is simply there. Use inside a ListView where a
/// [SereneStagger] column does not fit: `SereneRise(delay: SereneStagger.delayFor(i), ...)`.
class SereneRise extends StatefulWidget {
  const SereneRise({super.key, required this.child, this.delay = Duration.zero, this.rise = 10, this.duration = SereneMotion.arriveShort});
  final Widget child;
  final Duration delay;

  /// How far below its place it starts, in dp (8 to 12 is calm).
  final double rise;
  final Duration duration;

  @override
  State<SereneRise> createState() => _SereneRiseState();
}

class _SereneRiseState extends State<SereneRise> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: widget.delay + widget.duration);
  late final Animation<double> _t = CurvedAnimation(
    parent: _c,
    curve: Interval(
      widget.delay.inMicroseconds / (widget.delay + widget.duration).inMicroseconds,
      1,
      curve: SereneMotion.expoOut,
    ),
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (_reduceMotion(context)) {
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
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (_, child) => Opacity(
          opacity: _t.value.clamp(0.0, 1.0),
          child: Transform.translate(offset: Offset(0, (1 - _t.value) * widget.rise), child: child),
        ),
      );
}

/// A column whose children fade in and rise 10 dp one after another (50 ms apart,
/// each over 0.5 s, expo.out), once, the first time it is shown. After that it is an
/// ordinary column. With disableAnimations everything is there at once.
class SereneStagger extends StatelessWidget {
  const SereneStagger({
    super.key,
    required this.children,
    this.step = const Duration(milliseconds: 50),
    this.rise = 10,
    this.crossAxisAlignment = CrossAxisAlignment.stretch,
    this.mainAxisSize = MainAxisSize.min,
  });
  final List<Widget> children;
  final Duration step;
  final double rise;
  final CrossAxisAlignment crossAxisAlignment;
  final MainAxisSize mainAxisSize;

  /// The usual delay for item [index] (50 ms apart, held at 8 steps so a long list
  /// does not keep the last rows waiting).
  static Duration delayFor(int index, {Duration step = const Duration(milliseconds: 50)}) => step * (index < 8 ? index : 8);

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: crossAxisAlignment,
        mainAxisSize: mainAxisSize,
        children: [
          for (var i = 0; i < children.length; i++) SereneRise(delay: delayFor(i, step: step), rise: rise, child: children[i]),
        ],
      );
}
