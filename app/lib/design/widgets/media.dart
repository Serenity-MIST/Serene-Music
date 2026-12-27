import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../covers.dart';
import '../fit.dart';
import '../icons.dart';
import '../tokens.dart';
import 'basics.dart';
import 'download_mark.dart';
import 'marquee.dart';
import 'buttons.dart';
import 'pressable.dart';
import '../text_format.dart';

/// Second line of a row or card: optional downloaded mark, then text (meta style, ellipsised).
/// Used under every title in track rows, tiles, capsules, circles.
class SubtitleLine extends StatelessWidget {
  const SubtitleLine(this.text, {super.key, this.downloaded = false, this.style, this.center = false, this.gap = 6, this.mark});
  final double gap;

  /// Drawn before the text instead of the plain downloaded mark (a [SereneDownloadMark]).
  final Widget? mark;
  final String text;
  final bool downloaded;
  final TextStyle? style;
  final bool center;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        // On a line too narrow for it (big text beside a lot of buttons) the mark is left out
        // rather than overflowing.
        final showMark = (mark != null || downloaded) && !(c.maxWidth.isFinite && c.maxWidth < 64);
        return Row(
          mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
          mainAxisAlignment: center ? MainAxisAlignment.center : MainAxisAlignment.start,
          children: [
            if (showMark) ...[mark ?? const DownloadedMark(), SizedBox(width: gap)],
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style ?? SereneType.meta)),
          ],
        );
      });
}

/// A list row, round 2 big sizes: round cover, two lines, trailing widget, 14 dp gaps,
/// at least 72 real dp high (64 when [compact]; grows with big text); title 17 sp, second
/// line 14 sp. [pilled] is the surface pill version.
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
    this.downloadMark,
    this.statusLabel,
    this.scrollTitle = false,
    this.scrollActive = true,
  });
  final String title;
  final String? subtitle;

  /// The title scrolls with a [SereneMarquee] when it does not fit (the playing song). Off: one line with "...".
  final bool scrollTitle;

  /// False (paused): the scrolling title rests at its start and runs no ticker.
  final bool scrollActive;

  /// Spoken after the title ("now playing"), for state the picture shows but the words don't.
  final String? statusLabel;

  /// A [SereneDownloadMark] drawn before the second line (wins over [downloaded]).
  final Widget? downloadMark;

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
    double r(double v) => SereneFit.realDp(context, v);
    final titleStyle = SereneType.row.copyWith(color: titleColor);
    final Widget titleWidget = scrollTitle
        ? SereneMarquee(title, longPressShowsFull: false, active: scrollActive, style: titleStyle)
        : Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: titleStyle);
    final body = Row(children: [
      // The cover is decoration: the title and artist already say what the row is.
      if (cover != null) ...[ExcludeSemantics(child: cover!), SizedBox(width: r(SereneSizes.rowGap))],
      Expanded(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          statusLabel == null
              ? titleWidget
              : Semantics(label: '$title, $statusLabel', excludeSemantics: true, child: titleWidget),
          if (subtitle != null)
            Padding(
              padding: EdgeInsets.only(top: r(2)),
              child: onSubtitleTap == null
                  ? SubtitleLine(subtitle!, downloaded: downloaded, mark: downloadMark)
                  : Semantics(
                      button: true,
                      onTap: onSubtitleTap,
                      child: GestureDetector(behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: onSubtitleTap, child: SubtitleLine(subtitle!, downloaded: downloaded, mark: downloadMark)),
                    ),
            ),
        ]),
      ),
      if (trailing != null) ...[SizedBox(width: r(SereneSizes.rowGap)), trailing!],
    ]);
    final h = r(compact ? SereneSizes.rowHCompact : SereneSizes.rowH);
    Widget w = PressableSurface(
      onTap: unavailable ? null : onTap,
      announceWhenDisabled: unavailable,
      color: pilled ? SereneColors.surface : SereneColors.transparent,
      pressed: SereneColors.surface2,
      minHeight: h,
      padding: pilled ? EdgeInsets.fromLTRB(r(8), r(4), r(20), r(4)) : EdgeInsets.symmetric(vertical: r(4)),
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
    this.coverGradient,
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
    this.onPressDown,
    this.onMore,
    this.onLikeTap,
    this.onArtistTap,
    this.downloadStatus,
    this.downloadProgress,
  });
  final String title;
  final String artist;

  /// Download state shown as a [SereneDownloadMark] before the artist: queued, downloading
  /// (with [downloadProgress]) or done. Null falls back to [downloaded] (true = done).
  final SereneDownloadStatus? downloadStatus;

  /// 0 to 1, while [downloadStatus] is downloading.
  final double? downloadProgress;

  /// When set, tapping the artist line calls this instead of [onTap].
  final VoidCallback? onArtistTap;

  /// Override the default [CoverArt] entirely.
  final Widget? cover;
  final ImageProvider? coverImage;
  final Gradient? coverGradient;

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

  /// Fires the moment a pointer touches the row (before any tap is decided).
  final VoidCallback? onPressDown;
  final VoidCallback? onMore;
  final VoidCallback? onLikeTap;

  @override
  Widget build(BuildContext context) {
    final size = SereneFit.realDp(context, compact ? SereneSizes.rowCoverCompact : SereneSizes.rowCover);
    double r(double v) => SereneFit.realDp(context, v);
    Widget art = cover ??
        CoverArt(image: coverImage, gradient: coverGradient, cover: coverArt, size: size, grey: unavailableOffline, ring: nowPlaying ? dp(4) : null);
    if (nowPlaying && cover != null) {
      // The mockup's `box-shadow: 0 0 0 4px amber`: a ring hugging the cover, outside it.
      art = DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: SereneColors.on, spreadRadius: dp(4))]), child: art);
    }
    final status = downloadStatus ?? (downloaded ? SereneDownloadStatus.done : SereneDownloadStatus.none);
    // The mark never taller than the artist line, so the row keeps its height.
    final markSize = math.min(r(SereneDownloadMarkSize.small.dp), MediaQuery.textScalerOf(context).scale(SereneType.meta.fontSize ?? 14) * 1.2);
    final mark = status == SereneDownloadStatus.none
        ? null
        : SereneDownloadMark(status: status, progress: downloadProgress ?? 0, markSize: SereneDownloadMarkSize.small, size: markSize);
    final trailing = Row(mainAxisSize: MainAxisSize.min, children: [
      if (liked || onLikeTap != null)
        SerenePressable(
          onTap: onLikeTap,
          semanticLabel: liked ? 'Unlike' : 'Like',
          announceWhenDisabled: true,
          shape: const CircleBorder(),
          pressedColor: SereneColors.fill,
          // At least 48 real dp to hit, whatever the icon size.
          child: Container(
            constraints: BoxConstraints(minWidth: SereneFit.minTapOf(context), minHeight: SereneFit.minTapOf(context)),
            alignment: Alignment.center,
            padding: EdgeInsets.all(r(10)),
            child: SereneIcon(liked ? SereneIcons.heartFilled : SereneIcons.heart, size: r(SereneSizes.iconButtonGlyph), color: liked ? SereneColors.on : SereneColors.ink3),
          ),
        ),
      if (nowPlaying)
        NowPlayingBars(animate: isPlayingAnimation, size: r(24))
      else if (duration != null)
        Text(duration!, style: SereneType.meta.tabular),
      if (onMore != null) ...[
        SizedBox(width: r(4)),
        IconCircleButton(icon: SereneIcons.moreHorizontal, onPressed: onMore, surface: false, tooltip: 'More'),
      ],
    ]);
    final row = MediaRow(
      title: title,
      subtitle: artist,
      cover: art,
      downloaded: downloaded,
      downloadMark: mark,
      statusLabel: [if (unavailableOffline) 'not available offline', if (nowPlaying) 'now playing'].join(', ').isEmpty
          ? null
          : [if (unavailableOffline) 'not available offline', if (nowPlaying) 'now playing'].join(', '),
      compact: compact,
      titleColor: nowPlaying ? SereneColors.on : null,
      scrollTitle: nowPlaying,
      scrollActive: isPlayingAnimation,
      trailing: trailing,
      onTap: onTap,
      onSubtitleTap: unavailableOffline ? null : onArtistTap,
      unavailable: unavailableOffline,
    );
    final out = rank == null
        ? row
        : Row(children: [
            SizedBox(width: r(28), child: Text('$rank', textAlign: TextAlign.center, style: SereneType.chip.copyWith(color: nowPlaying ? SereneColors.on : SereneColors.ink3))),
            SizedBox(width: r(8)),
            Expanded(child: row),
          ]);
    final down = onPressDown;
    if (down == null) return out;
    // Fires at pointer down so playback can start before the finger lifts; taps still work.
    return Listener(behavior: HitTestBehavior.translucent, onPointerDown: (_) => down(), child: out);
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
    this.gradient,
    this.cover,
    this.color,
    this.downloaded = false,
    this.unavailable = false,
    this.coverSize = 76,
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
  final Gradient? gradient;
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

  static TextStyle get _name => SereneType.caption.copyWith(height: 1.3, color: SereneColors.ink, fontSize: 40 / 2.7);

  @override
  Widget build(BuildContext context) {
    Widget art = CoverArt(image: image, gradient: gradient, cover: cover, color: color, size: coverSize, grey: unavailable, icon: icon, iconColor: iconColor, iconSize: iconSize, child: coverChild);
    if (heroTag != null) art = Hero(tag: heroTag!, child: art);
    art = ExcludeSemantics(child: art); // the name below says what it is
    Widget w = SerenePressable(
      onTap: unavailable ? null : onTap,
      announceWhenDisabled: unavailable,
      pressedColor: SereneColors.transparent,
      child: SizedBox(
        width: width,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          art,
          SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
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
  const ArtistCircle({super.key, required this.name, this.image, this.gradient = SereneCovers.artist, this.coverSize = 76, this.onTap, this.unavailable = false});
  final String name;
  final ImageProvider? image;
  final Gradient? gradient;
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
    this.gradient,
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
  final Gradient? gradient;
  final SereneCover? cover;
  final bool downloaded;
  final VoidCallback? onTap;

  static TextStyle get _name => SereneType.rowStrong.px(42).copyWith(height: 1.2);
  static TextStyle get _sub => SereneType.caption.copyWith(color: SereneColors.ink70);

  @override
  Widget build(BuildContext context) => SerenePressable(
        onTap: onTap,
        pressedColor: SereneColors.transparent,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Container(
          width: SereneSpace.capsuleW,
          height: SereneSpace.capsuleH,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: tint, borderRadius: SereneRadii.capsule),
          child: Column(children: [
            DecoratedBox(
              decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.coverSmall),
              child: ExcludeSemantics(child: _hero(heroTag, CoverArt(image: image, gradient: gradient, cover: cover, size: SereneSpace.capsuleCover))),
            ),
            const SizedBox(height: 12),
            Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: TextAlign.center, style: _name),
            const SizedBox(height: 2),
            SubtitleLine(subtitle, downloaded: downloaded, center: true, gap: dp(10), style: _sub),
          ]),
        ),
        ),
      );
}

/// Two-up pill tile (board 05 `.tile`): 110 px surface pill, padding 0 30 0 10, a
/// 90 px cover, 20 px gap, title 700 30/1.2, second line 400 28/1.25 ink2 2 px below.
/// Home offline "Ready offline" grid (465 px wide, 30 px apart, 20 px between rows).
class MediaTile extends StatelessWidget {
  const MediaTile({super.key, required this.title, required this.subtitle, this.image, this.gradient, this.cover, this.downloaded = false, this.onTap, this.heroTag});
  final String title;
  final String subtitle;
  final ImageProvider? image;
  final Gradient? gradient;
  final SereneCover? cover;
  final bool downloaded;
  final VoidCallback? onTap;

  /// Hero tag for the cover.
  final Object? heroTag;

  static TextStyle get _title => SereneType.rowStrong.px(44).copyWith(height: 1.2);

  @override
  Widget build(BuildContext context) => PressableSurface(
        onTap: onTap,
        button: true,
        color: SereneColors.surface,
        minHeight: SereneFit.realDp(context, 56),
        padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 6), SereneFit.realDp(context, 6), SereneFit.realDp(context, 16), SereneFit.realDp(context, 6)),
        child: Row(children: [
          ExcludeSemantics(child: _hero(heroTag, CoverArt(image: image, gradient: gradient, cover: cover, size: SereneFit.realDp(context, 44)))),
          SizedBox(width: SereneFit.realDp(context, 12)),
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
  const TopResultCard({super.key, required this.title, required this.subtitle, this.image, this.gradient, this.cover, this.downloaded = false, this.playing = false, this.onTap, this.onPlayPause, this.heroTag, this.onArtistTap});
  final String title;
  final String subtitle;

  /// When set, tapping the second line calls this instead of [onTap].
  final VoidCallback? onArtistTap;
  final ImageProvider? image;
  final Gradient? gradient;
  final SereneCover? cover;
  final bool downloaded;
  final bool playing;
  final VoidCallback? onTap;
  final VoidCallback? onPlayPause;

  /// Hero tag for the cover.
  final Object? heroTag;

  static TextStyle get _title => SereneType.title.px(56).copyWith(height: 1.15, letterSpacing: dp(56) * -0.01);

  @override
  Widget build(BuildContext context) => PressableSurface(
        onTap: onTap,
        button: true,
        color: SereneColors.surface,
        minHeight: SereneFit.realDp(context, 104),
        padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 10), SereneFit.realDp(context, 8), SereneFit.realDp(context, 16), SereneFit.realDp(context, 8)),
        child: Row(children: [
          ExcludeSemantics(child: _hero(heroTag, CoverArt(image: image, gradient: gradient, cover: cover, size: SereneFit.realDp(context, 84), ring: playing ? dp(4) : null))),
          SizedBox(width: SereneFit.realDp(context, 14)),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, style: _title.copyWith(color: playing ? SereneColors.on : SereneColors.ink)),
              SizedBox(height: dp(6)),
              if (onArtistTap == null)
                SubtitleLine(subtitle, downloaded: downloaded)
              else
                Semantics(button: true, onTap: onArtistTap, child: GestureDetector(behavior: HitTestBehavior.opaque, excludeFromSemantics: true, onTap: onArtistTap, child: SubtitleLine(subtitle, downloaded: downloaded))),
            ]),
          ),
          SizedBox(width: SereneFit.realDp(context, 12)),
          PlayDisc(playing: playing, onPressed: onPlayPause, size: SereneFit.realDp(context, SereneSizes.playDisc)),
        ]),
      );
}

/// Ink disc: the main play button, 48 real dp by default ([size] in layout units), with a
/// ground play or pause glyph at 46% of the disc.
class PlayDisc extends StatelessWidget {
  const PlayDisc({super.key, required this.playing, this.onPressed, this.size});
  final bool playing;
  final VoidCallback? onPressed;
  final double? size;
  @override
  Widget build(BuildContext context) {
    final size = this.size ?? SereneFit.realDp(context, SereneSizes.playDisc);
    // One node: a button named Play or Pause (dimmed when there is no action).
    return SerenePressable(
          onTap: onPressed,
          semanticLabel: playing ? 'Pause' : 'Play',
          announceWhenDisabled: true,
          shape: const CircleBorder(),
          pressedColor: SereneColors.transparent,
          touchMinWidth: SereneFit.minTapOf(context),
          touchMinHeight: SereneFit.minTapOf(context),
          child: Container(
            width: size,
            height: size,
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.strong),
            child: SereneIcon(playing ? SereneIcons.pause : SereneIcons.play, size: size * 0.46, color: SereneColors.onStrong),
          ),
        );
  }
}

/// Section label (tokens.css `.t-section`, 700 40/1.2 −1%) with an optional "See all"
/// or a count (meta) on the right, on the same baseline. "Made for you",
/// "Recently played", "Ready offline · 21 items", "Needs a connection" ([dim]).
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.onSeeAll, this.seeAllLabel = 'See all', this.trailingText, this.dim = false, this.topGap, this.padding = const EdgeInsets.symmetric(horizontal: SereneSpace.gutter)});
  final String title;
  final VoidCallback? onSeeAll;
  final String seeAllLabel;

  /// Plain right-hand text such as "21 items". Ignored when [onSeeAll] is set.
  final String? trailingText;

  /// Dim title ("Needs a connection").
  final bool dim;

  /// Extra space above the title in real dp (default 16, on top of the caller's own gap).
  final double? topGap;
  final EdgeInsetsGeometry padding;
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding.add(EdgeInsets.only(top: SereneFit.realDp(context, topGap ?? SereneSizes.gapSectionTop - 12), bottom: SereneFit.realDp(context, SereneSizes.gapSectionBottom - 12))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Semantics(header: true, child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.section.copyWith(color: dim ? SereneColors.ink3 : SereneColors.ink)))),
          if (onSeeAll != null)
            SerenePressable(
              onTap: onSeeAll,
              semanticLabel: '$seeAllLabel, $title',
              pressedColor: SereneColors.fill,
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: SereneFit.realDp(context, 12)),
                child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Text(seeAllLabel, style: SereneType.meta),
                  SereneIcon(SereneIcons.chevronRight, size: SereneFit.realDp(context, SereneSizes.chevron), color: SereneColors.ink2),
                ]),
              ),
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

  static TextStyle get _value => SereneType.hero.px(72).copyWith(height: 1.1).tabular;
  static TextStyle get _caption => SereneType.meta.copyWith(fontSize: dp(28)).tabular;

  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minHeight: dp(200)),
        padding: EdgeInsets.fromLTRB(dp(80), dp(26), dp(trailing == null ? 60 : 90), dp(20)),
        decoration: BoxDecoration(color: tint ?? SereneColors.surface, borderRadius: SereneRadii.pill),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: SereneType.meta.tabular),
              SizedBox(height: dp(2)),
              // Wraps at big text sizes instead of being cut short.
              Text(value, style: _value),
              if (caption != null) ...[SizedBox(height: dp(2)), Text(caption!, style: _caption)],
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
  Widget build(BuildContext context) => ExcludeSemantics(
        child: SizedBox(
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
        ),
      );
}

/// All-time listening capsule (board 01 Profile): 300 px high, radius 150, a 120°
/// gradient from the cover tint to surface (70%), padding 46 80; label meta, the hero
/// figure 6 px below, caption meta 10 px below; a 160 px [StreakDisc] at right 70, top 70.
class ListeningCapsule extends StatelessWidget {
  const ListeningCapsule({super.key, required this.label, required this.value, this.caption, this.streakDays, this._tint});
  final String label;
  final String value;
  final String? caption;
  final int? streakDays;
  final Color? _tint;
  Color get tint => _tint ?? SereneColors.tintCapsule;
  @override
  Widget build(BuildContext context) => Container(
        constraints: BoxConstraints(minHeight: dp(300)),
        decoration: BoxDecoration(
          borderRadius: SereneRadii.capsule,
          gradient: LinearGradient(
            // CSS 120deg on a 960 x 300 box: the gradient line runs corner to corner.
            begin: const Alignment(-_cos120, -_sin120),
            end: const Alignment(_cos120, _sin120),
            colors: [tint, SereneColors.surface],
            stops: const [0, 0.7],
          ),
        ),
        // The text takes the width left after the disc and a clear gap, and shrinks to fit it
        // (SereneFitLabel); the disc keeps its size and its spot (right 70, top 70).
        child: Padding(
          padding: EdgeInsets.only(left: dp(80), right: dp(streakDays == null ? 260 : 70)),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(top: dp(46)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SereneFitLabel(label, textAlign: TextAlign.start, style: SereneType.meta.tabular),
                  SizedBox(height: dp(6)),
                  SereneFitLabel(value, textAlign: TextAlign.start, style: SereneType.hero.tabular),
                  if (caption != null) ...[SizedBox(height: dp(10)), SereneFitLabel(caption!, textAlign: TextAlign.start, style: SereneType.meta.tabular)],
                ]),
              ),
            ),
            if (streakDays != null) ...[
              SizedBox(width: dp(30)),
              Padding(padding: EdgeInsets.only(top: dp(70)), child: StreakDisc(days: streakDays!)),
            ],
          ]),
        ),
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
    // The disc grows (never the text) when the label "day streak" would not fit inside it.
    final labelStyle = SereneType.tag.copyWith(fontSize: dp(24) * k, color: SereneColors.ground);
    final tp = TextPainter(
      text: TextSpan(text: 'day streak', style: labelStyle),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
      maxLines: 1,
    )..layout();
    final d = math.max(size, tp.width * 1.3);
    tp.dispose();
    return Semantics(
      label: '$days day streak',
      excludeSemantics: true,
      child: Container(
      width: d,
      height: d,
      decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.on),
      // A decorative figure in a fixed disc: its text stops growing at 1.2x (like the other
      // display cards), so the number never spills out of the circle.
      child: MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.2,
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Text('$days', style: SereneType.hero.copyWith(fontSize: dp(56) * k, height: null, letterSpacing: 0, color: SereneColors.ground).tabular),
        Transform.translate(
          offset: Offset(0, -dp(4) * k),
          child: Text('day streak', maxLines: 1, softWrap: false, style: labelStyle),
        ),
      ]),
      ),
    ),
    );
  }
}

Widget _hero(Object? tag, Widget child) => tag == null ? child : Hero(tag: tag, child: child);
