/// The colour and the big shapes of a PC page: a wash of the app's colour from the
/// top, a head with a large cover and a name as big as fits, and panels in that colour.
library;

import 'package:flutter/material.dart';

import '../design.dart';
import 'pc_kit.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/design/theme/theme_art.dart';

/// The app's colour from the top of the space, gone by [height].
class PcWash extends StatelessWidget {
  const PcWash({super.key, this.height = 520});

  /// Real pixels.
  final double height;
  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: Container(
      height: px(height),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [PcTones.wash, for (final t in const [0.42, 0.8]) Color.lerp(PcTones.wash, PcColors.content, t)!, PcColors.content],
          stops: const [0, 0.42, 0.74, 1],
        ),
      ),
      child: switch (themeArt(ThemeArt.panel)) {
        final f? => Align(alignment: Alignment.topRight, child: ThemePicture(f, height: px(260), align: Alignment.topRight)),
        _ => null,
      },
    ),
  );
}

/// A panel in the app's colour, lighter at its top left.
class PcToneBox extends StatelessWidget {
  const PcToneBox({super.key, required this.child, this.padding});
  final Widget child;
  final EdgeInsets? padding;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: PcRadius.panel,
      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [PcTones.wash, PcTones.stuck]),
    ),
    child: Padding(padding: padding ?? EdgeInsets.all(px(24)), child: child),
  );
}

/// The name of a page, as big as fits its line; two lines when even a small one does not.
class PcBigName extends StatelessWidget {
  const PcBigName(this.text, {super.key, this.most = 60});
  final String text;

  /// The biggest it gets, in real pixels.
  final double most;

  static TextStyle style(double size) => SereneType.hero.copyWith(fontSize: px(size), height: 1.08, fontWeight: FontWeight.w900, letterSpacing: px(size) * -0.025);

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final sizes = [for (final s in const [84.0, 72.0, 60.0, 52.0, 44.0, 38.0, 32.0, 26.0]) if (s <= most * PcLook.big.value.by) s];
      final scale = MediaQuery.textScalerOf(context);
      for (final s in sizes) {
        final p = TextPainter(text: TextSpan(text: text, style: style(s)), textDirection: Directionality.of(context), textScaler: scale, maxLines: 1)..layout();
        final fits = p.width <= box.maxWidth;
        p.dispose();
        if (fits) return Text(text, maxLines: 1, style: style(s));
      }
      return Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: style(sizes.last));
    },
  );
}

/// The top of a page about one thing: its cover, its name, and a line or two.
class PcHead extends StatelessWidget {
  const PcHead({super.key, required this.cover, required this.kind, required this.title, this.under = const []});
  final Widget Function(double size) cover;
  final String kind, title;
  final List<Widget> under;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= px(900), mid = box.maxWidth >= px(620);
      final size = pxBig(wide ? 176 : mid ? 144 : 112);
      return Padding(
        padding: EdgeInsets.fromLTRB(PcSize.gutter, px(wide ? 32 : 12), PcSize.gutter, px(24)),
        child: Row(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: SereneColors.shadow45, offset: Offset(0, px(10)), blurRadius: px(40))]),
              child: cover(size),
            ),
            SizedBox(width: px(wide ? 32 : 24)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(kind, style: PcType.cell.copyWith(fontWeight: FontWeight.w600)),
                  SizedBox(height: px(6)),
                  Semantics(header: true, child: PcBigName(title, most: wide ? 60 : mid ? 46 : 36)),
                  if (under.isNotEmpty) SizedBox(height: px(14)),
                  ...under,
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// The one big Play of a page or a tile.
class PcPlay extends StatelessWidget {
  const PcPlay({super.key, required this.name, required this.onTap, this.size = 56, this.playing = false, this.shadow = false});
  final String name;
  final VoidCallback? onTap;

  /// Real pixels.
  final double size;
  final bool playing, shadow;
  @override
  Widget build(BuildContext context) {
    final on = onTap != null;
    return DecoratedBox(
      decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: shadow ? [BoxShadow(color: SereneColors.shadow45, offset: Offset(0, px(6)), blurRadius: px(14))] : null),
      child: PcTap(
        onTap: onTap,
        label: name,
        tooltip: name,
        radius: BorderRadius.circular(px(size)),
        color: on ? SereneColors.on : SereneColors.fill,
        hover: const Color(0x33FFFFFF),
        builder: (context, active, _) => AnimatedScale(
          scale: active && on ? 1.06 : 1,
          duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 120),
          child: SizedBox.square(
            dimension: px(size),
            child: Center(child: SereneIcon(playing ? SereneIcons.pause : SereneIcons.play, size: px(size * 0.4), color: on ? SereneColors.ground : SereneColors.ink3)),
          ),
        ),
        child: const SizedBox.shrink(),
      ),
    );
  }
}

/// The buttons under a page's head. They stay at the top while the songs scroll, with
/// the page's name beside Play.
class PcActions extends SliverPersistentHeaderDelegate {
  const PcActions({required this.play, required this.title, required this.actions, this.end = const []});
  final Widget play;
  final String title;
  final List<Widget> actions, end;

  @override
  double get maxExtent => px(80);
  @override
  double get minExtent => px(68);

  @override
  Widget build(BuildContext context, double shrink, bool overlaps) {
    final stuck = shrink > px(4);
    return SizedBox.expand(
      child: ColoredBox(
      color: !stuck
          ? SereneColors.transparent
          : PcTones.stuck,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              play,
              SizedBox(width: px(16)),
              if (stuck && box.maxWidth > px(560))
                Flexible(
                  child: Padding(
                    padding: EdgeInsets.only(right: px(16)),
                    child: ExcludeSemantics(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.section)),
                  ),
                ),
              for (final a in actions) ...[a, SizedBox(width: px(4))],
              const Spacer(),
              ...end,
            ],
          ),
        ),
      ),
      ),
    );
  }

  @override
  bool shouldRebuild(PcActions old) => true;
}

/// Marks a page that lies on a wash: its own background stays clear.
class PcOnWash extends InheritedWidget {
  const PcOnWash({super.key, required super.child});
  static Color ground(BuildContext context) => context.dependOnInheritedWidgetOfExactType<PcOnWash>() == null ? PcColors.content : SereneColors.transparent;
  @override
  bool updateShouldNotify(PcOnWash old) => false;
}
