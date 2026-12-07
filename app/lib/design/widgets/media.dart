import 'package:flutter/material.dart';
import '../covers.dart';
import '../fit.dart';
import '../icons.dart';
import '../tokens.dart';
import 'basics.dart';
import 'buttons.dart';

/// Second line of a row or card: optional downloaded mark, then text (meta style, ellipsised).
/// Used under every title in track rows, tiles, capsules, circles.
class SubtitleLine extends StatelessWidget {
  const SubtitleLine(this.text, {super.key, this.downloaded = false, this.style, this.center = false, this.gap = 12 / 2.7});
  final double gap;
  final String text;
  final bool downloaded;
  final TextStyle? style;
  final bool center;
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
        mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
        children: [
          if (downloaded) ...[const DownloadedMark(), SizedBox(width: gap)],
          Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style ?? SereneType.meta)),
        ],
      );
}

/// A list row (tokens.css `.row`): round cover, two lines, trailing widget, 28 px gaps,
/// 120 px high (108 when [compact]); title 400 36/1.25, second line meta 2 px below.
/// [pilled] is the surface pill version (padding 12 40 12 12).
class MediaRow extends StatelessWidget {
  const MediaRow({
    super.key,
    required this.title,
    this.subtitle,
    this.cover,
    this.trailing,
    this.downloaded = false,
    this.onTap,
    this.pilled = false,
    this.compact = false,
    this.titleColor,
    this.unavailable = false,
    this.onSubtitleTap,
  });
  final String title;
  final String? subtitle;

  /// When set, the second line is its own tap target (e.g. open the artist).
  final VoidCallback? onSubtitleTap;

  /// Normally a [CoverArt]; any round widget works (an icon disc, folder, ...).
  final Widget? cover;
  final Widget? trailing;
  final bool downloaded;
  final VoidCallback? onTap;
  final bool pilled;
  final bool compact;
  final Color? titleColor;
  final bool unavailable;

  @override
  Widget build(BuildContext context) {
    final body = Row(children: [
      if (cover != null) ...[cover!, SizedBox(width: dp(28))],
      Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row.copyWith(color: titleColor)),
          if (subtitle != null)
            Padding(
              padding: EdgeInsets.only(top: dp(2)),
              child: onSubtitleTap == null
                  ? SubtitleLine(subtitle!, downloaded: downloaded)
                  : GestureDetector(behavior: HitTestBehavior.opaque, onTap: onSubtitleTap, child: SubtitleLine(subtitle!, downloaded: downloaded)),
            ),
        ]),
      ),
      if (trailing != null) ...[SizedBox(width: dp(28)), trailing!],
    ]);
    // At least 48 real dp to tap (fix #18), whatever the phone's scale.
    final rowH = compact ? SereneSpace.compactRowH : SereneSpace.rowH;
    final minTap = SereneFit.minTapOf(context);
    final h = rowH > minTap ? rowH : minTap;
    Widget w = PressableSurface(
      onTap: unavailable ? null : onTap,
      color: pilled ? SereneColors.surface : SereneColors.transparent,
      pressed: SereneColors.surface2,
      height: h,
      padding: pilled ? EdgeInsets.fromLTRB(dp(12), 0, dp(40), 0) : null,
      child: Align(alignment: Alignment.centerLeft, child: body),
    );
    if (unavailable) w = Opacity(opacity: 0.35, child: w);
    return w;
  }
}

/// Song row: cover, title, artist, duration, liked heart, downloaded mark, now-playing bars,
/// more button, and the greyed 35% "can't play offline" state.
/// Playlist, Search results, Queue, Album, Artist top songs (boards 01, 03, 05).
class TrackRow extends StatelessWidget {
  const TrackRow({
    super.key,
    required this.title,
    required this.artist,
    this.cover,
    this.coverImage,
    this.coverGradient = SereneCovers.lowTide,
    this.coverArt,
    this.duration,
    this.liked = false,
    this.downloaded = false,
    this.unavailableOffline = false,
    this.nowPlaying = false,
    this.isPlayingAnimation = true,
    this.compact = false,
    this.rank,
    this.onTap,
    this.onMore,
    this.onLikeTap,
    this.onArtistTap,
  });
  final String title;
  final String artist;

  /// When set, tapping the artist line calls this instead of [onTap].
  final VoidCallback? onArtistTap;

  /// Override the default [CoverArt] entirely.
  final Widget? cover;
  final ImageProvider? coverImage;
  final Gradient coverGradient;

  /// A made-up cover (exact mockup art); wins over [coverGradient].
  final SereneCover? coverArt;

  /// Pre-formatted, e.g. `3:48`.
  final String? duration;
  final bool liked;
  final bool downloaded;

  /// Offline and not on the phone: 35% opacity, grey cover, not tappable.
  final bool unavailableOffline;

  /// Current song: amber title, amber ring on the cover, bars instead of duration.
  final bool nowPlaying;
  final bool isPlayingAnimation;
  final bool compact;

  /// Optional leading rank number (Stats lists).
  final int? rank;
  final VoidCallback? onTap;
  final VoidCallback? onMore;
  final VoidCallback? onLikeTap;

  @override
  Widget build(BuildContext context) {
    final size = compact ? dp(88) : SereneSpace.rowCover;
    Widget art = cover ??
        CoverArt(image: coverImage, gradient: coverGradient, cover: coverArt, size: size, grey: unavailableOffline, ring: nowPlaying ? dp(4) : null);
    if (nowPlaying && cover != null) {
      // The mockup's `box-shadow: 0 0 0 4px amber`: a ring hugging the cover, outside it.
      art = DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: SereneColors.amber, spreadRadius: dp(4))]), child: art);
    }
    final trailing = Row(mainAxisSize: MainAxisSize.min, children: [
      if (liked || onLikeTap != null)
        GestureDetector(
          onTap: onLikeTap,
          behavior: HitTestBehavior.opaque,
          child: Padding(
            padding: EdgeInsets.all(dp(12)),
            child: SereneIcon(liked ? SereneIcons.heartFilled : SereneIcons.heart, size: dp(44), color: liked ? SereneColors.amber : SereneColors.ink3),
          ),
        ),
      if (nowPlaying)
        NowPlayingBars(animate: isPlayingAnimation)
      else if (duration != null)
        Text(duration!, style: SereneType.meta),
      if (onMore != null) ...[
        SizedBox(width: dp(12)),
        IconCircleButton(icon: SereneIcons.moreHorizontal, onPressed: onMore, size: dp(80), surface: false, tooltip: 'More'),
      ],
    ]);
    final row = MediaRow(
      title: title,
      subtitle: artist,
      cover: art,
      downloaded: downloaded,
      compact: compact,
      titleColor: nowPlaying ? SereneColors.amber : null,
      trailing: trailing,
      onTap: onTap,
      onSubtitleTap: unavailableOffline ? null : onArtistTap,
      unavailable: unavailableOffline,
    );
    return Semantics(
      label: '$title, $artist${downloaded ? ', downloaded' : ''}${unavailableOffline ? ', not available offline' : ''}${nowPlaying ? ', now playing' : ''}',
      child: rank == null
          ? row
          : Row(children: [
              SizedBox(width: dp(44), child: Text('$rank', textAlign: TextAlign.center, style: SereneType.chip.copyWith(color: nowPlaying ? SereneColors.amber : SereneColors.ink3))),
              SizedBox(width: dp(28)),
              Expanded(child: row),
            ]),
    );
  }
}

/// Round tile (board 05 `.circ`): a cover circle over a centred one-line name,
/// 210 px wide, name 400 28/1.3 in ink 12 px below, the downloaded mark 10 px before
/// it. Covers are 170 px (Home "Recently played") or 120 px (Search "Albums and
/// playlists"). Also Library grid and Pinned.
class AlbumCard extends StatelessWidget {
  const AlbumCard({
    super.key,
    required this.title,
    this.subtitle,
    this.image,
    this.gradient = SereneCovers.lowTide,
    this.cover,
    this.color,
    this.downloaded = false,
    this.unavailable = false,
    this.coverSize = 170 / 2.7,
    this.width = SereneSpace.circleTileW,
    this.onTap,
    this.coverChild,
    this.icon,
    this.iconColor,
    this.iconSize,
    this.heroTag,
  });
  final String title;
  final String? subtitle;
  final ImageProvider? image;
  final Gradient gradient;
  final SereneCover? cover;

  /// Flat disc instead of art (surface-2 folder).
  final Color? color;
  final bool downloaded;

  /// Offline and not playable: 35% opacity and a grey cover.
  final bool unavailable;
  final double coverSize;
  final double width;
  final VoidCallback? onTap;
  final Widget? coverChild;

  /// A [SereneIconData] (an old Material IconData still works).
  final Object? icon;
  final Color? iconColor;
  final double? iconSize;

  /// Hero tag for the cover, so it can fly into its page.
  final Object? heroTag;

  static final _name = SereneType.caption.copyWith(height: 1.3, color: SereneColors.ink);

  @override
  Widget build(BuildContext context) {
    Widget art = CoverArt(image: image, gradient: gradient, cover: cover, color: color, size: coverSize, grey: unavailable, icon: icon, iconColor: iconColor, iconSize: iconSize, child: coverChild);
    if (heroTag != null) art = Hero(tag: heroTag!, child: art);
    Widget w = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: unavailable ? null : onTap,
      child: SizedBox(
        width: width,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          art,
          SizedBox(height: dp(12)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (downloaded) ...[const DownloadedMark(), SizedBox(width: dp(10))],
            Flexible(child: Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _name)),
          ]),
          if (subtitle != null) Text(subtitle!, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: SereneType.caption.copyWith(height: 1.3)),
        ]),
      ),
    );
    if (unavailable) w = Opacity(opacity: 0.35, child: w);
    return w;
  }
}

/// Artist as a circle with the name underneath (Home, Search, Library > Artists).
/// Without art it shows the made-up artist cover.
class ArtistCircle extends StatelessWidget {
  const ArtistCircle({super.key, required this.name, this.image, this.gradient = SereneCovers.artist, this.coverSize = 170 / 2.7, this.onTap, this.unavailable = false});
  final String name;
  final ImageProvider? image;
  final Gradient gradient;
  final double coverSize;
  final VoidCallback? onTap;
  final bool unavailable;
  @override
  Widget build(BuildContext context) => AlbumCard(title: name, image: image, gradient: gradient, coverSize: coverSize, onTap: onTap, unavailable: unavailable);
}

/// Daily Mix capsule (board 05 `.cap`): 300 x 470 px, radius 150, filled with the
/// cover's dark tone; a 260 px cover at 20,20 with the cover shadow (0 30 60 at 45%),
/// the name 700 32/1.2 centred at 304, the second line 400 28/1.25 ink 70% at 356
/// with the downloaded mark 10 px before it. Home "Made for you", "Ready offline".
class CapsuleCard extends StatelessWidget {
  const CapsuleCard({
    super.key,
    required this.title,
    required this.subtitle,
    this.tint = SereneColors.tint,
    this.image,
    this.gradient = SereneCovers.lowTide,
    this.cover,
    this.downloaded = false,
    this.onTap,
    this.heroTag,
  });
  final String title;
  final String subtitle;

  /// Hero tag for the cover, so it can fly into the next page.
  final Object? heroTag;

  /// Capsule fill: the cover's dark tone (mockup: #123f48 Low Tide, #45182a Lantern,
  /// #1c2848 North, #18361f Bloom, #4a2a1c Ember).
  final Color tint;
  final ImageProvider? image;
  final Gradient gradient;
  final SereneCover? cover;
  final bool downloaded;
  final VoidCallback? onTap;

  static final _name = SereneType.rowStrong.copyWith(fontSize: dp(32), height: 1.2);
  static final _sub = SereneType.caption.copyWith(color: SereneColors.ink70);

  @override
  Widget build(BuildContext context) => GestureDetector(
        onTap: onTap,
        child: Container(
          width: SereneSpace.capsuleW,
          height: SereneSpace.capsuleH,
          decoration: BoxDecoration(color: tint, borderRadius: SereneRadii.capsule),
          child: Stack(children: [
            Positioned(
              left: dp(20),
              top: dp(20),
              child: DecoratedBox(
                decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.coverSmall),
                child: _hero(heroTag, CoverArt(image: image, gradient: gradient, cover: cover, size: SereneSpace.capsuleCover)),
              ),
            ),
            Positioned(left: 0, right: 0, top: dp(304), child: Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: _name)),
            Positioned(left: dp(20), right: dp(20), top: dp(356), child: SubtitleLine(subtitle, downloaded: downloaded, center: true, gap: dp(10), style: _sub)),
          ]),
        ),
      );
}

/// Two-up pill tile (board 05 `.tile`): 110 px surface pill, padding 0 30 0 10, a
/// 90 px cover, 20 px gap, title 700 30/1.2, second line 400 28/1.25 ink2 2 px below.
/// Home offline "Ready offline" grid (465 px wide, 30 px apart, 20 px between rows).
class MediaTile extends StatelessWidget {
  const MediaTile({super.key, required this.title, required this.subtitle, this.image, this.gradient = SereneCovers.lowTide, this.cover, this.downloaded = false, this.onTap, this.heroTag});
  final String title;
  final String subtitle;
  final ImageProvider? image;
  final Gradient gradient;
  final SereneCover? cover;
  final bool downloaded;
  final VoidCallback? onTap;

  /// Hero tag for the cover.
  final Object? heroTag;

  static final _title = SereneType.rowStrong.copyWith(fontSize: dp(30), height: 1.2);

  @override
  Widget build(BuildContext context) => PressableSurface(
        onTap: onTap,
        color: SereneColors.surface,
        height: SereneSpace.pillH,
        padding: EdgeInsets.fromLTRB(dp(10), 0, dp(30), 0),
        child: Row(children: [
          _hero(heroTag, CoverArt(image: image, gradient: gradient, cover: cover, size: dp(90))),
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

/// Top result card (board 05 `.top-card`): 200 px surface pill, padding 0 30 0 20,
/// 30 px gaps, a 160 px cover (amber ring when playing), title 700 48/1.15 −1% (amber
/// when playing), second line meta 6 px below, and a 96 px play disc. Search.
class TopResultCard extends StatelessWidget {
  const TopResultCard({super.key, required this.title, required this.subtitle, this.image, this.gradient = SereneCovers.lowTide, this.cover, this.downloaded = false, this.playing = false, this.onTap, this.onPlayPause, this.heroTag, this.onArtistTap});
  final String title;
  final String subtitle;

  /// When set, tapping the second line calls this instead of [onTap].
  final VoidCallback? onArtistTap;
  final ImageProvider? image;
  final Gradient gradient;
  final SereneCover? cover;
  final bool downloaded;
  final bool playing;
  final VoidCallback? onTap;
  final VoidCallback? onPlayPause;

  /// Hero tag for the cover.
  final Object? heroTag;

  static final _title = SereneType.title.px(48).copyWith(height: 1.15, letterSpacing: dp(48) * -0.01);

  @override
  Widget build(BuildContext context) => PressableSurface(
        onTap: onTap,
        color: SereneColors.surface,
        height: dp(200),
        padding: EdgeInsets.fromLTRB(dp(20), 0, dp(30), 0),
        child: Row(children: [
          _hero(heroTag, CoverArt(image: image, gradient: gradient, cover: cover, size: dp(160), ring: playing ? dp(4) : null)),
          SizedBox(width: dp(30)),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _title.copyWith(color: playing ? SereneColors.amber : SereneColors.ink)),
              SizedBox(height: dp(6)),
              if (onArtistTap == null)
                SubtitleLine(subtitle, downloaded: downloaded)
              else
                GestureDetector(behavior: HitTestBehavior.opaque, onTap: onArtistTap, child: SubtitleLine(subtitle, downloaded: downloaded)),
            ]),
          ),
          SizedBox(width: dp(30)),
          PlayDisc(playing: playing, onPressed: onPlayPause),
        ]),
      );
}

/// Ink disc (board 05 `.play-disc`, 96 px; mini player 92 px) with a 40 px ground
/// play or pause glyph.
class PlayDisc extends StatelessWidget {
  const PlayDisc({super.key, required this.playing, this.onPressed, this.size = 96 / 2.7});
  final bool playing;
  final VoidCallback? onPressed;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: playing ? 'Pause' : 'Play',
        child: GestureDetector(
          onTap: onPressed,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.ink),
            child: SereneIcon(playing ? SereneIcons.pause : SereneIcons.play, size: size * 40 / 96, color: SereneColors.ground),
          ),
        ),
      );
}

/// Section label (tokens.css `.t-section`, 700 40/1.2 −1%) with an optional "See all"
/// or a count (meta) on the right, on the same baseline. "Made for you",
/// "Recently played", "Ready offline · 21 items", "Needs a connection" ([dim]).
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.onSeeAll, this.seeAllLabel = 'See all', this.trailingText, this.dim = false, this.padding = const EdgeInsets.symmetric(horizontal: SereneSpace.gutter)});
  final String title;
  final VoidCallback? onSeeAll;
  final String seeAllLabel;

  /// Plain right-hand text such as "21 items". Ignored when [onSeeAll] is set.
  final String? trailingText;

  /// Dim title ("Needs a connection").
  final bool dim;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.section.copyWith(color: dim ? SereneColors.ink3 : SereneColors.ink))),
          if (onSeeAll != null)
            GestureDetector(
              onTap: onSeeAll,
              behavior: HitTestBehavior.opaque,
              child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                Text(seeAllLabel, style: SereneType.meta),
                SereneIcon(SereneIcons.chevronRight, size: dp(36), color: SereneColors.ink2),
              ]),
            )
          else if (trailingText != null)
            Text(trailingText!, style: SereneType.meta),
        ]),
      );
}

/// Stat pill (board 05 `.listen`): a 200 px surface pill, padding 26 0 0 80; label
/// meta, value 900 72/1.1 −3%, caption meta 28 px, 2 px apart; [trailing] sits 90 px
/// from the right. Home "This week" (with [ListeningBars]), Recap figures.
class StatPill extends StatelessWidget {
  const StatPill({super.key, required this.label, required this.value, this.caption, this.trailing, this.tint});
  final String label;
  final String value;
  final String? caption;
  final Widget? trailing;
  final Color? tint;

  static final _value = SereneType.hero.px(72).copyWith(height: 1.1);
  static final _caption = SereneType.meta.copyWith(fontSize: dp(28));

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minHeight: dp(200)),
        padding: EdgeInsets.fromLTRB(dp(80), dp(26), dp(trailing == null ? 60 : 90), dp(20)),
        decoration: BoxDecoration(color: tint ?? SereneColors.surface, borderRadius: SereneRadii.pill),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: SereneType.meta),
              SizedBox(height: dp(2)),
              Text(value, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _value),
              if (caption != null) ...[SizedBox(height: dp(2)), Text(caption!, maxLines: 1, overflow: TextOverflow.ellipsis, style: _caption)],
            ]),
          ),
          if (trailing != null) Padding(padding: EdgeInsets.only(top: dp(14)), child: trailing),
        ]),
      );
}

/// The week's listening bars (board 05 `.listen .bars`): 24 px pills 12 px apart in a
/// 120 px box, ink 20%, today's in ink. [values] are 0..1 of the box height.
class ListeningBars extends StatelessWidget {
  const ListeningBars({super.key, required this.values, this.highlightLast = true});
  final List<double> values;
  final bool highlightLast;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: dp(120),
        child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < values.length; i++) ...[
            if (i > 0) SizedBox(width: dp(12)),
            Container(
              width: dp(24),
              height: dp(120) * values[i].clamp(0.0, 1.0),
              decoration: BoxDecoration(color: highlightLast && i == values.length - 1 ? SereneColors.ink : SereneColors.tagFill.withValues(alpha: 0.2), borderRadius: SereneRadii.pill),
            ),
          ],
        ]),
      );
}

/// All-time listening capsule (board 01 Profile): 300 px high, radius 150, a 120°
/// gradient from the cover tint to surface (70%), padding 46 80; label meta, the hero
/// figure 6 px below, caption meta 10 px below; a 160 px [StreakDisc] at right 70, top 70.
class ListeningCapsule extends StatelessWidget {
  const ListeningCapsule({super.key, required this.label, required this.value, this.caption, this.streakDays, this.tint = SereneColors.tintCapsule});
  final String label;
  final String value;
  final String? caption;
  final int? streakDays;
  final Color tint;
  @override
  Widget build(BuildContext context) => Container(
        height: dp(300),
        decoration: BoxDecoration(
          borderRadius: SereneRadii.capsule,
          gradient: LinearGradient(
            // CSS 120deg on a 960 x 300 box: the gradient line runs corner to corner.
            begin: Alignment(-_cos120, -_sin120),
            end: Alignment(_cos120, _sin120),
            colors: [tint, SereneColors.surface],
            stops: const [0, 0.7],
          ),
        ),
        child: Stack(children: [
          Padding(
            padding: EdgeInsets.fromLTRB(dp(80), dp(46), dp(260), 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: SereneType.meta),
              SizedBox(height: dp(6)),
              Text(value, maxLines: 1, softWrap: false, overflow: TextOverflow.visible, style: SereneType.hero),
              if (caption != null) ...[SizedBox(height: dp(10)), Text(caption!, maxLines: 1, softWrap: false, style: SereneType.meta)],
            ]),
          ),
          if (streakDays != null) Positioned(right: dp(70), top: dp(70), child: StreakDisc(days: streakDays!)),
        ]),
      );

  // Direction of CSS 120deg (0deg = up, clockwise) as unit x/y, applied to the box via Alignment.
  static const _cos120 = 0.8660254; // sin(120deg)
  static const _sin120 = 0.5; // -cos(120deg)
}

/// Amber disc with the streak count (board 01 Profile): 160 px, the number 900 56,
/// "day streak" 700 24 pulled 4 px up, in ground.
class StreakDisc extends StatelessWidget {
  const StreakDisc({super.key, required this.days, this.size = 160 / 2.7});
  final int days;
  final double size;
  @override
  Widget build(BuildContext context) {
    final k = size / dp(160);
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amber),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text('$days', style: SereneType.hero.copyWith(fontSize: dp(56) * k, height: null, letterSpacing: 0, color: SereneColors.ground)),
        Transform.translate(
          offset: Offset(0, -dp(4) * k),
          child: Text('day streak', style: SereneType.tag.copyWith(fontSize: dp(24) * k, color: SereneColors.ground)),
        ),
      ]),
    );
  }
}

Widget _hero(Object? tag, Widget child) => tag == null ? child : Hero(tag: tag, child: child);
