import 'package:flutter/material.dart';
import '../covers.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';
import 'basics.dart';
import 'buttons.dart';
import 'media.dart';

/// Page header: the 64 px title with an optional 96 px round back button (24 px gap,
/// ink arrow: Settings pages) or a [leading] mark (the logo on Home: 16 px gap), and
/// trailing round buttons 20 px apart (Library: search + "+").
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
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Row(children: [
          if (onBack != null) ...[IconCircleButton(icon: SereneIcons.back, iconColor: SereneColors.ink, onPressed: onBack, tooltip: 'Back'), SizedBox(width: dp(24))],
          if (leading != null) ...[leading!, SizedBox(width: dp(16))],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.title),
              if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(8)), child: Text(subtitle!, style: SereneType.meta)),
            ]),
          ),
          for (final a in actions) ...[SizedBox(width: dp(20)), a],
        ]),
      );
}

/// Floating mini player (tokens.css `.mini`): a 1000 x 120 px pill filled with the
/// cover tint, an 80 px cover at 20,20 inside a 4 px ring (r 46 on a 100 box at
/// 10,10, ink 18% track, amber progress), title 700 34 and artist meta at 136,18, and
/// a 92 px ink play/pause disc at 888,14 with a 40 px glyph.
class MiniPlayer extends StatelessWidget {
  const MiniPlayer({super.key, required this.title, required this.artist, this.image, this.gradient = SereneCovers.lowTide, this.cover, this.tint = SereneColors.miniPlayerDefault, this.progress = 0, this.playing = true, this.onTap, this.onPlayPause, this.heroTag, this.onArtistTap});
  final String title;
  final String artist;

  /// When set, tapping the artist line calls this instead of [onTap].
  final VoidCallback? onArtistTap;
  final ImageProvider? image;
  final Gradient gradient;
  final SereneCover? cover;

  /// Pill fill. For a cover tint use [SereneColors.miniTint].
  final Color tint;
  final double progress;
  final bool playing;
  final VoidCallback? onTap;
  final VoidCallback? onPlayPause;

  /// Hero tag for the cover, so it can fly into Now Playing.
  final Object? heroTag;
  @override
  Widget build(BuildContext context) {
    Widget art = CoverArt(image: image, gradient: gradient, cover: cover, size: dp(80));
    if (heroTag != null) art = Hero(tag: heroTag!, child: art);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: tint),
        duration: SereneMotion.colour,
        curve: SereneMotion.power2InOut,
        builder: (_, c, child) => Container(
          height: SereneSpace.miniPlayerH,
          decoration: BoxDecoration(color: c, borderRadius: SereneRadii.pill),
          child: child,
        ),
        child: Stack(children: [
          Positioned(left: dp(20), top: dp(20), child: art),
          Positioned(left: dp(12), top: dp(12), child: ProgressRing(progress: progress, size: dp(96), stroke: dp(4), trackColor: SereneColors.ringTrack)),
          Positioned(
            left: dp(136),
            top: dp(18),
            right: dp(130),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: SereneType.rowStrong.copyWith(height: _normal)),
              if (onArtistTap == null)
                Text(artist, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: SereneType.meta)
              else
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onArtistTap,
                  child: Text(artist, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: SereneType.meta),
                ),
            ]),
          ),
          Positioned(right: dp(20), top: dp(14), child: PlayDisc(playing: playing, onPressed: onPlayPause, size: dp(92))),
        ]),
      ),
    );
  }
}

/// CSS "normal" line height for Inter (hhea ascender + descender).
const double _normal = 1.21;

class NavItem {
  const NavItem(this.icon, this.label);

  /// A [SereneIconData] (an old Material IconData still works).
  final Object icon;
  final String label;
}

/// Floating nav (tokens.css `.nav`): a 1000 x 150 px surface pill with 15/25 px
/// padding; four 120 px high tabs with a 50 px icon over a 400 28 px label in ink3.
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
      height: SereneSpace.navH,
      padding: EdgeInsets.symmetric(horizontal: dp(25), vertical: dp(15)),
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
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
            child: Container(decoration: const BoxDecoration(color: SereneColors.fillStrong, borderRadius: SereneRadii.pill)),
          ),
          Row(children: [
            for (var i = 0; i < items.length; i++)
              Expanded(
                child: Semantics(
                  button: true,
                  selected: i == index,
                  label: items[i].label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => onChanged(i),
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: i == index ? SereneColors.ink : SereneColors.ink3),
                      duration: SereneMotion.arriveShort,
                      curve: SereneMotion.expoOut,
                      builder: (_, col, _) => Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                        _navIcon(items[i].icon, col!),
                        Text(items[i].label, maxLines: 1, softWrap: false, style: SereneType.navLabel.copyWith(color: col)),
                      ]),
                    ),
                  ),
                ),
              ),
          ]),
        ]);
      }),
    );
  }

  static Widget _navIcon(Object icon, Color c) => ExcludeSemantics(child: SizedBox.square(dimension: dp(50), child: Center(child: sereneGlyph(icon, size: dp(50), color: c))));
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
  /// player (1700 - 1560 px).
  static const chromeRoom = 140 / 2.7;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final hasChrome = miniPlayer != null || nav != null;
    // On a phone with a gesture or button bar keep the nav clear of it.
    final navGap = mq.viewPadding.bottom + dp(12) > SereneSpace.navBottom ? mq.viewPadding.bottom + dp(12) : SereneSpace.navBottom;
    final navTop = nav == null ? null : navGap + SereneSpace.navH;
    final content = Stack(children: [
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        bottom: hasChrome ? navGap + SereneSpace.navH + dp(20) : 0,
        child: SafeArea(bottom: !hasChrome, child: body),
      ),
      if (miniPlayer != null)
        Positioned(left: SereneSpace.floatSide, right: SereneSpace.floatSide, bottom: (navTop ?? navGap) + dp(nav == null ? 0 : 40), child: miniPlayer!),
      if (nav != null) Positioned(left: SereneSpace.floatSide, right: SereneSpace.floatSide, bottom: navGap, child: nav!),
    ]);
    final t = tint;
    // How far the floating chrome reaches up, so message pop-ups sit above it.
    final miniTop = miniPlayer == null ? 0.0 : (navTop ?? navGap) + dp(nav == null ? 0 : 40) + SereneSpace.miniPlayerH;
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
