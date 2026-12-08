/// Page-local Home pieces: greeting, capsule and tile with a cover hero, and the
/// tint of a named mockup cover. The capsule and tile copy the design widgets
/// (`CapsuleCard`, `MediaTile`) and only add the hero; swap back when the design
/// system takes a `heroTag` (see the Home report).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../design/design.dart';
import '../../helpers.dart';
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
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: SereneSpace.capsuleW,
        height: SereneSpace.capsuleH,
        decoration: BoxDecoration(color: capsuleTint(artworkUrl, id), borderRadius: SereneRadii.capsule),
        child: Stack(children: [
          Positioned(
            left: dp(20),
            top: dp(20),
            child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.coverSmall), child: art),
          ),
          // Names scroll (MOTION.md 11); the line keeps the height the plain text had.
          Positioned(left: 0, right: 0, top: dp(304), child: SizedBox(height: _name.fontSize! * _name.height!, child: SereneMarquee(title, textAlign: TextAlign.center, style: _name, scroll: true))),
          Positioned(left: dp(20), right: dp(20), top: dp(356), child: SubtitleLine(subtitle, downloaded: downloaded, center: true, gap: dp(10), style: _sub)),
        ]),
      ),
    );
  }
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
