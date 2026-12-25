/// Page-local Home pieces: greeting, capsule and tile with a cover hero, and the
/// tint of a named mockup cover. The capsule and tile copy the design widgets
/// (`CapsuleCard`, `MediaTile`) and only add the hero; swap back when the design
/// system takes a `heroTag` (see the Home report).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../design/design.dart';
import '../../helpers.dart';
import 'card_colors.dart';
import 'word_safe_title.dart';
import '../../widgets.dart';

/// "Good night" (00:00-04:59) / "Good morning" / "Good afternoon" / "Good evening" (17:00 on). Tests override the clock.
final homeClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

String greetingFor(DateTime now) {
  final h = now.hour;
  if (h < 5) return 'Good night';
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}

/// Dark tone of a mockup cover for the capsule fill; other covers use their gradient's dark end.
Color capsuleTint(String? artworkUrl, String? id) {
  final name = (artworkUrl != null && artworkUrl.startsWith(namedCoverPrefix)) ? artworkUrl.substring(namedCoverPrefix.length) : null;
  return switch (name) {
    'lowTide' => SereneColors.tintCapsule,
    'lantern' => SereneColors.capsuleLantern,
    'north' => SereneColors.capsuleNorth,
    'bloom' => SereneColors.capsuleBloom,
    'ember' => SereneColors.capsuleEmber,
    _ => tintFor(coverFor(artworkUrl, id)),
  };
}

/// Daily Mix capsule: 300 x 470 px, 260 px cover with the small cover shadow.
class HomeCapsule extends StatelessWidget {
  const HomeCapsule({
    super.key,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    this.downloaded = false,
    this.onTap,
    this.hero = true,
  });
  final String id;
  final String title;
  final String subtitle;
  final String? artworkUrl;
  final bool downloaded;
  final VoidCallback? onTap;
  final bool hero;

  static final _name = SereneType.rowStrong.copyWith(fontSize: dp(32), height: 1.2);
  static final _sub = SereneType.caption.copyWith(color: SereneColors.ink70);

  @override
  Widget build(BuildContext context) {
    Widget art = CoverArt(image: imageFor(artworkUrl), gradient: coverFor(artworkUrl, id), size: SereneSpace.capsuleCover);
    art = CoverHero(id: id, enabled: hero, child: art);
    final colors = cardColorsFor(capsuleTint(artworkUrl, id));
    final nameStyle = _name.copyWith(color: colors.title);
    // The top and bottom curves are half the width, and the cover sits in the middle of the top
    // curve with the same gap all round, so it never pokes out of the card.
    const edge = (SereneSpace.capsuleW - SereneSpace.capsuleCover) / 2;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: SereneSpace.capsuleW,
        height: SereneSpace.capsuleH,
        decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(SereneSpace.capsuleW / 2)),
        child: Stack(children: [
          Positioned(
            left: edge,
            top: edge,
            child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.coverSmall), child: art),
          ),
          // Names scroll (MOTION.md 11); the line keeps the height the plain text had.
          Positioned(left: 0, right: 0, top: dp(304), child: SizedBox(height: fitText(context, _name.fontSize! * _name.height!), child: SereneMarquee(title, textAlign: TextAlign.center, style: nameStyle, scroll: true))),
          Positioned(left: dp(20), right: dp(20), top: dp(356), child: SubtitleLine(subtitle, downloaded: downloaded, center: true, gap: dp(10), style: _sub.copyWith(color: colors.sub))),
        ]),
      ),
    );
  }
}

/// A mix card for the Mixes grid: as wide as its grid cell, the cover in the middle of the top
/// curve with an even gap, the name over up to two lines, the second line under it. The words
/// take their colour from the card ([cardColorsFor]), so they read on light and dark cards.
class HomeMixCard extends StatelessWidget {
  const HomeMixCard({
    super.key,
    required this.id,
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    this.downloaded = false,
    this.onTap,
  });
  final String id;
  final String title;
  final String subtitle;
  final String? artworkUrl;
  final bool downloaded;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        final gap = w * 0.09;
        final cover = w - 2 * gap;
        final colors = cardColorsFor(capsuleTint(artworkUrl, id));
        final nameStyle = SereneType.rowStrong.copyWith(fontSize: dp(32), height: 1.2, color: colors.title);
        final subStyle = SereneType.caption.copyWith(color: colors.sub);
        // Two lines are always kept for the name, so the cards in a row are the same height.
        final nameH = nameStyle.fontSize! * nameStyle.height! * 2;
        return GestureDetector(
          onTap: onTap,
          child: Container(
            key: ValueKey('mix-card-$id'),
            width: w,
            padding: EdgeInsets.fromLTRB(gap, gap, gap, w * 0.22),
            decoration: BoxDecoration(color: colors.card, borderRadius: BorderRadius.circular(w / 2)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              CoverHero(
                id: id,
                child: DecoratedBox(
                  key: ValueKey('mix-cover-$id'),
                  decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.coverSmall),
                  child: CoverArt(image: imageFor(artworkUrl), gradient: coverFor(artworkUrl, id), size: cover),
                ),
              ),
              SizedBox(height: dp(14)),
              SizedBox(height: nameH, child: MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.noScaling), child: WordSafeTitle(title, textAlign: TextAlign.center, style: nameStyle))),
              SubtitleLine(subtitle, downloaded: downloaded, center: true, gap: dp(10), style: subStyle),
            ]),
          ),
        );
      });
}

/// Two-up pill tile: 110 px surface pill, 90 px cover, bold title, second line with the disc.
class HomeTile extends StatelessWidget {
  const HomeTile({super.key, required this.id, required this.title, required this.subtitle, required this.artworkUrl, this.downloaded = false, this.liked = false, this.onTap, this.hero = true});
  final String id;
  final String title;
  final String subtitle;
  final String? artworkUrl;
  final bool downloaded;
  final bool liked;
  final VoidCallback? onTap;
  final bool hero;

  static final _title = SereneType.rowStrong.copyWith(fontSize: dp(30), height: 1.2);

  @override
  Widget build(BuildContext context) {
    final art = CoverHero(
      id: id,
      enabled: hero,
      child: CoverArt(
        image: imageFor(artworkUrl),
        gradient: liked ? SereneCovers.liked : coverFor(artworkUrl, id),
        size: SereneFit.realDp(context, SereneSizes.rowCover),
      ),
    );
    return PressableSurface(
      onTap: onTap,
      color: SereneColors.surface,
      height: SereneFit.realDp(context, SereneSizes.rowH),
      padding: EdgeInsets.fromLTRB(dp(10), 0, dp(30), 0),
      child: Row(children: [
        art,
        SizedBox(width: dp(20)),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _title),
            SizedBox(height: dp(2)),
            SubtitleLine(subtitle, downloaded: downloaded, style: SereneType.caption),
          ]),
        ),
      ]),
    );
  }
}

/// Horizontal strip with the gutter on both sides and a fixed gap.
class HStrip extends StatelessWidget {
  const HStrip({super.key, required this.height, required this.gap, required this.children});
  final double height;
  final double gap;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          itemCount: children.length,
          separatorBuilder: (_, _) => SizedBox(width: gap),
          itemBuilder: (_, i) => children[i],
        ),
      );
}

/// The week's seven bars for the Home pill (board 05 `.listen .bars`): 24 px pills,
/// 12 px apart, in a 120 px box. Always seven bars: a day with little or no listening
/// keeps a short stub, the busiest day fills the box, today's bar is bright and the
/// other days are dim. [minutes] is oldest first; the last one is today.
class HomeWeekBars extends StatelessWidget {
  const HomeWeekBars({super.key, required this.minutes});
  final List<int> minutes;

  /// Shortest bar, a round dot as wide as the bar.
  static const stubPx = 24.0;
  static const boxPx = 120.0;

  /// The busiest day's bar (the mockup's tallest is 116 of the 120 box).
  static const maxPx = 116.0;

  /// Bar heights in px of the mockup (for tests): stub up to the box, scaled to the busiest day.
  static List<double> heights(List<int> minutes) {
    final days = minutes.length >= 7 ? minutes.sublist(minutes.length - 7) : [for (var i = 0; i < 7 - minutes.length; i++) 0, ...minutes];
    final top = days.fold<int>(0, (a, b) => b > a ? b : a);
    return [for (final d in days) top <= 0 ? stubPx : (maxPx * (d / top)).clamp(stubPx, maxPx)];
  }

  @override
  Widget build(BuildContext context) {
    final hs = heights(minutes);
    return SizedBox(
      height: dp(boxPx),
      child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < hs.length; i++) ...[
          if (i > 0) SizedBox(width: dp(12)),
          Container(
            width: dp(24),
            height: dp(hs[i]),
            decoration: BoxDecoration(
              color: i == hs.length - 1 ? SereneColors.ink : SereneColors.ink.withValues(alpha: 0.2),
              borderRadius: SereneRadii.pill,
            ),
          ),
        ],
      ]),
    );
  }
}

/// "Jump back in": two tiles per row. Each tile is a 48 dp cover, the title on up to two
/// lines (so "Hey There Delilah" shows in full at 360 dp; the tile grows, it has a minimum
/// height and no fixed one) and the artist or owner under it on one line.
class HomeJumpList extends StatelessWidget {
  const HomeJumpList({super.key, required this.items, this.maxItems = 6, this.animateIndicator = true});
  final List<JumpBackInItem> items;
  final int maxItems;
  final bool animateIndicator;

  @override
  Widget build(BuildContext context) {
    final shown = items.take(maxItems).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final gap = SereneFit.realDp(context, SereneSizes.gapInside);
    const cols = 2;
    final animate = animateIndicator && !MediaQuery.disableAnimationsOf(context);
    final rows = <Widget>[];
    for (var i = 0; i < shown.length; i += cols) {
      if (i > 0) rows.add(SizedBox(height: gap));
      rows.add(Row(children: [
        for (var c = 0; c < cols; c++) ...[
          if (c > 0) SizedBox(width: gap),
          Expanded(child: i + c < shown.length ? _JumpRow(shown[i + c], animate: animate) : const SizedBox.shrink()),
        ],
      ]));
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
    );
  }
}

class _JumpRow extends StatelessWidget {
  const _JumpRow(this.item, {required this.animate});
  final JumpBackInItem item;
  final bool animate;

  static final _title = SereneType.rowStrong.px(42).copyWith(height: 1.2);

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final cover = r(SereneSizes.rowCover);
    final playing = item.playing;
    return PressableSurface(
      onTap: item.onTap,
      button: true,
      color: SereneColors.surface,
      minHeight: r(SereneSizes.rowH),
      padding: EdgeInsets.fromLTRB(r(6), r(8), r(6), r(8)),
      child: Row(children: [
        ExcludeSemantics(
          child: item.art != null
              ? SizedBox(width: cover, height: cover, child: ClipOval(child: FittedBox(fit: BoxFit.cover, child: item.art)))
              : CoverArt(image: item.image, cover: item.cover, gradient: item.gradient == null ? null : LinearGradient(colors: item.gradient!), size: cover, ring: playing ? dp(3) : null),
        ),
        SizedBox(width: r(6)),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            WordSafeTitle(item.title, style: _title.copyWith(color: playing ? SereneColors.amber : SereneColors.ink)),
            if (item.subtitle != null) ...[
              SizedBox(height: dp(2)),
              SubtitleLine(item.subtitle!, style: SereneType.caption),
            ],
          ]),
        ),
        if (playing) ...[SizedBox(width: r(8)), Semantics(label: 'Now playing', excludeSemantics: true, child: NowPlayingBars(animate: animate, size: r(20)))],
      ]),
    );
  }
}
