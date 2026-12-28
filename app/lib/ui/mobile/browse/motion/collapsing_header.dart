/// The album and artist page header that reacts to scrolling (plan #109 to #112):
/// the big cover drifts at half speed, shrinks and fades; a small title fades into the
/// top bar once the big one passes under it; the round play button docks in the bar when
/// the page's buttons scroll away; the cover-colour wash turns to solid ground.
/// Pulling down past the top grows the cover to 110% (give the list
/// [BouncingScrollPhysics]).
library;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../../../design/design.dart';

/// The scroll offset at which the widget under [key] reaches the top of its list, or
/// null while it is not built or measured yet.
double? scrollOffsetOf(GlobalKey key) {
  final box = key.currentContext?.findRenderObject();
  if (box is! RenderBox || !box.attached || !box.hasSize) return null;
  final viewport = RenderAbstractViewport.maybeOf(box);
  if (viewport == null) return null;
  try {
    return viewport.getOffsetToReveal(box, 0).offset;
  } catch (_) {
    return null;
  }
}

double _offset(ScrollController c) => c.positions.length == 1 ? c.position.pixels : 0.0;

/// Reads the cover's colours once and hands the tint to [builder] (null until known, or
/// when there is no picture).
class CoverTint extends StatefulWidget {
  const CoverTint({super.key, required this.image, required this.builder});
  final ImageProvider? image;
  final Widget Function(BuildContext context, Color? tint) builder;
  @override
  State<CoverTint> createState() => _CoverTintState();
}

class _CoverTintState extends State<CoverTint> {
  Color? _tint;

  @override
  void initState() {
    super.initState();
    _read();
  }

  @override
  void didUpdateWidget(CoverTint old) {
    super.didUpdateWidget(old);
    if (old.image != widget.image) _read();
  }

  Future<void> _read() async {
    final img = widget.image;
    if (img == null) return;
    try {
      final c = await sereneCoverColors(img);
      if (mounted && widget.image == img) setState(() => _tint = c.tint);
    } catch (_) {/* keep the default wash */}
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _tint);
}

/// The coloured wash behind a page, fading to the new colour when the cover's colour
/// arrives.
class TintBackdrop extends StatelessWidget {
  const TintBackdrop({super.key, required this.tint, this.full = false});
  final Color tint;
  final bool full;
  @override
  Widget build(BuildContext context) => Positioned.fill(
        child: TweenAnimationBuilder<Color?>(
          tween: ColorTween(end: tint),
          duration: SereneMotion.colour,
          curve: SereneMotion.move,
          builder: (_, c, _) => DecoratedBox(
            decoration: BoxDecoration(
              color: SereneColors.ground,
              gradient: full ? SereneColors.tintBg(c ?? tint) : SereneColors.tintTop(c ?? tint),
            ),
          ),
        ),
      );
}

/// The header cover: half-speed drift, shrink and fade as the page scrolls up, and up to
/// 110% when pulled down past the top.
class ParallaxCover extends StatelessWidget {
  const ParallaxCover({super.key, required this.scroll, required this.height, required this.child});
  final ScrollController scroll;

  /// Cover height (layout units); the fade finishes after most of it has scrolled away.
  final double height;
  final Widget child;

  static const double maxPullScale = 1.10;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: scroll,
        child: RepaintBoundary(child: child),
        builder: (context, child) {
          final off = _offset(scroll);
          if (off <= 0) {
            final s = 1 + (maxPullScale - 1) * (-off / (height * 0.5)).clamp(0.0, 1.0);
            return Transform.scale(scale: s, child: child);
          }
          final t = (off / (height * 0.8)).clamp(0.0, 1.0);
          return Opacity(
            opacity: 1 - t,
            child: Transform.translate(
              offset: Offset(0, off * 0.5),
              child: Transform.scale(scale: 1 - 0.15 * t, child: child),
            ),
          );
        },
      );
}

/// The colour fade behind a page, for the parts drawn over it ([CollapsingBar]).
class PageBackdrop extends InheritedWidget {
  const PageBackdrop({super.key, required this.gradient, required super.child});
  final LinearGradient gradient;

  static LinearGradient? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<PageBackdrop>()?.gradient;

  @override
  bool updateShouldNotify(PageBackdrop old) => old.gradient != gradient;
}

/// How far the top bar around a button has collapsed, 0 (open) to 1.
class BarCollapse extends InheritedWidget {
  const BarCollapse({super.key, required this.t, required super.child});
  final double t;

  static double of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<BarCollapse>()?.t ?? 0;

  @override
  bool updateShouldNotify(BarCollapse old) => old.t != t;
}

/// The colour of [g] (over the ground) at [y], a share of the page's height.
Color _backdropAt(LinearGradient? g, double y) {
  if (g == null) return SereneColors.ground;
  final c = Color.lerp(g.colors[0], g.colors[1], (y / g.stops![1]).clamp(0.0, 1.0))!;
  return Color.alphaBlend(c, SereneColors.ground);
}

/// The top bar over a scrolling page: [leading] and [trailing] buttons always; the small
/// [title] fades in once the widget under [titleKey] has passed under the bar; [dock]
/// (the round play button) appears once the widget under [dockKey] has; the background
/// goes from clear to the page's own colour there, with a soft lower edge, and the buttons
/// lose their circles on the way.
class CollapsingBar extends StatelessWidget {
  const CollapsingBar({
    super.key,
    required this.scroll,
    required this.titleKey,
    required this.title,
    required this.height,
    required this.topInset,
    required this.leading,
    this.trailing,
    this.dockKey,
    this.dock,
    this.backdrop,
  });

  /// The page's colour fade; the one of the [PageBackdrop] around when left out.
  final LinearGradient? backdrop;
  final ScrollController scroll;
  final GlobalKey titleKey;
  final String title;

  /// Bar height under the status bar (layout units).
  final double height;

  /// Status bar height; the solid background reaches up under it.
  final double topInset;
  final Widget leading;
  final Widget? trailing;
  final GlobalKey? dockKey;
  final Widget? dock;

  @override
  Widget build(BuildContext context) {
    const gap = SereneSpace.gutter;
    final behind = backdrop ?? PageBackdrop.maybeOf(context);
    final page = MediaQuery.sizeOf(context).height;
    final soft = SereneFit.realDp(context, 16);
    final solid = topInset + height;
    final (upper, lower) = (_backdropAt(behind, 0), _backdropAt(behind, solid / page));
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: height,
      child: AnimatedBuilder(
        animation: scroll,
        builder: (context, _) {
          final off = _offset(scroll);
          final titleAt = scrollOffsetOf(titleKey);
          final start = ((titleAt ?? height * 3) - height).clamp(1.0, double.infinity);
          final wash = (off / start).clamp(0.0, 1.0);
          final titleT = ((off - start) / (height * 0.6)).clamp(0.0, 1.0);
          final dockAt = dockKey == null ? null : scrollOffsetOf(dockKey!);
          final docked = dock != null && dockAt != null && off > dockAt - height;
          return BarCollapse(
            t: ((wash - 0.5) * 2).clamp(0.0, 1.0),
            child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                right: 0,
                top: -topInset,
                bottom: -soft,
                child: IgnorePointer(
                  child: DecoratedBox(
                    key: const ValueKey('collapsing-bar-fill'),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [upper.withValues(alpha: wash), lower.withValues(alpha: wash), lower.withValues(alpha: 0)],
                        stops: [0, solid / (solid + soft), 1],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: gap),
                  child: Row(children: [
                    leading,
                    SizedBox(width: dp(16)),
                    Expanded(
                      // Not built until it starts to show, so a page's title is on screen once.
                      child: titleT <= 0 ? const SizedBox.shrink() : Opacity(
                        opacity: titleT,
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: SereneType.row.copyWith(fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                    SizedBox(width: dp(16)),
                    if (dock != null) ...[
                      IgnorePointer(
                        ignoring: !docked,
                        child: AnimatedOpacity(
                          opacity: docked ? 1 : 0,
                          duration: SereneMotion.reduced(context) ? SereneMotion.fast : SereneMotion.short,
                          curve: SereneMotion.enter,
                          child: AnimatedScale(
                            scale: docked ? 1 : 0.8,
                            duration: SereneMotion.reduced(context) ? Duration.zero : SereneMotion.short,
                            curve: SereneMotion.enter,
                            child: dock,
                          ),
                        ),
                      ),
                      SizedBox(width: dp(16)),
                    ],
                    ?trailing,
                  ]),
                ),
              ),
            ],
            ),
          );
        },
      ),
    );
  }
}

/// A page body with the collapsing top bar: it owns the scroll controller and the title key,
/// and draws [CollapsingBar] over the list built by [builder]. The bar is clear at the top
/// and turns solid, with [title] in it, once the title in the list has scrolled under the
/// buttons, so rows never show through behind Back and More. Playlists, Liked, Downloaded
/// and mix pages use it (the album page does the same with its own controller).
///
/// [builder] gets the controller to give the list, the key to put on the big title, and the
/// bar height to leave free at the top of the list.
class CollapsingPage extends StatefulWidget {
  const CollapsingPage({super.key, required this.title, required this.leading, this.trailing, required this.builder});
  final String title;
  final Widget leading;
  final Widget? trailing;
  final Widget Function(BuildContext context, ScrollController scroll, GlobalKey titleKey, double barHeight) builder;

  @override
  State<CollapsingPage> createState() => _CollapsingPageState();
}

class _CollapsingPageState extends State<CollapsingPage> {
  final _scroll = ScrollController();
  final _titleKey = GlobalKey();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final barH = SereneFit.realDp(context, 64);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        widget.builder(context, _scroll, _titleKey, barH),
        CollapsingBar(
          key: const ValueKey('collapsing-bar'),
          scroll: _scroll,
          titleKey: _titleKey,
          title: widget.title,
          height: barH,
          topInset: MediaQuery.viewPaddingOf(context).top,
          leading: widget.leading,
          trailing: widget.trailing,
        ),
      ],
    );
  }
}
