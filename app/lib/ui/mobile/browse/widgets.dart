/// Shared Browse widgets: page frame, async states, track rows.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import 'actions.dart';
import 'helpers.dart';
import 'nav.dart' show openTrackArtist;
import 'providers.dart';

/// Frame for every Browse page: ground colour with the playing cover's tint
/// fading from the very top of the screen (under the status bar), and the
/// child kept below the status bar. The shell supplies the mini player and nav.
class PageFrame extends ConsumerWidget {
  const PageFrame({super.key, required this.child, this.tint, this.full = false});
  final Widget child;

  /// Overrides the playing cover's tint.
  final Color? tint;

  /// The whole-screen fade (`--tint-bg`, album page) instead of the top fade.
  final bool full;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Color t = tint ?? ref.watch(currentTintProvider);
    return Material(
      color: SereneColors.ground,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: t),
        duration: SereneMotion.colour,
        curve: SereneMotion.power2InOut,
        builder: (_, c, child) => DecoratedBox(
          decoration: BoxDecoration(
            gradient: full ? SereneColors.tintBg(c ?? t) : SereneColors.tintTop(c ?? t),
          ),
          child: child,
        ),
        child: SafeArea(bottom: false, child: SizedBox.expand(child: child)),
      ),
    );
  }
}

/// Loading skeleton, error with retry, or the data.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
    this.errorTitle = "Couldn't load this",
  });
  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;
  final String errorTitle;
  @override
  Widget build(BuildContext context) => value.ui(
    data: builder,
    loading: () => const LoadingSkeleton(),
    error: (e, _) => ErrorState(
      title: errorTitle,
      message: 'Something went wrong talking to the core. Try again in a moment.',
      onRetry: onRetry,
    ),
  );
}

/// A song row wired to likes, downloads, offline greying and the more sheet.
class BrowseTrackRow extends ConsumerWidget {
  const BrowseTrackRow({
    super.key,
    required this.track,
    required this.onPlay,
    this.rank,
    this.subtitle,
    this.trailingText,
    this.compact = true,
  });
  final Track track;
  final VoidCallback onPlay;
  final int? rank;

  /// Second line; defaults to the artist ("Song · Mara Ellis" in Search, the album on Artist).
  final String? subtitle;

  /// Replaces the duration ("48 plays" on Artist).
  final String? trailingText;

  /// Mockup rows are compact (88 px cover, 108 px row).
  final bool compact;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final isDl = dl.contains(track.id);
    final playable = trackPlayable(track, dl, offline);
    final playing = ref.watch(nowPlayingIdProvider) == track.id;
    // The mockups show no heart or more button on rows: long-press opens the more sheet.
    return GestureDetector(
      onLongPress: () => showTrackMore(context, ref, track, downloaded: isDl, offline: offline),
      child: TrackRow(
        title: track.title,
        artist: subtitle ?? track.artistDisplay,
        coverImage: imageFor(track.artworkUrl),
        coverGradient: coverFor(track.artworkUrl, track.albumId ?? track.id),
        duration: trailingText ?? formatDuration(track.durationMs),
        downloaded: isDl,
        unavailableOffline: !playable,
        nowPlaying: playing,
        compact: compact,
        rank: rank,
        onTap: onPlay,
        onArtistTap: track.artists.any((a) => a.artistId.isNotEmpty) ? () => openTrackArtist(context, track) : null,
      ),
    );
  }
}

/// Wraps a cover so it flies between screens (list item -> album / playlist /
/// artist page header). Use the same [id] (the album, playlist, mix or artist id)
/// on the list cover and the page header cover. Only one cover per id per
/// screen may carry the hero: pass [enabled] false for repeats.
class CoverHero extends StatelessWidget {
  const CoverHero({super.key, required this.id, required this.child, this.enabled = true});
  final String id;
  final Widget child;
  final bool enabled;

  static Object tag(String id) => 'cover:$id';

  @override
  Widget build(BuildContext context) => enabled
      ? Hero(
          tag: tag(id),
          // Straight flight, as in the concept video.
          createRectTween: (a, b) => RectTween(begin: a, end: b),
          child: child,
        )
      : child;
}

/// Horizontal strip of cards with the gutter on both sides.
class CardStrip extends StatelessWidget {
  const CardStrip({super.key, required this.children, this.height = 340});
  final List<Widget> children;
  final double height;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: dp(height),
    child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      itemCount: children.length,
      separatorBuilder: (_, _) => SizedBox(width: dp(30)),
      itemBuilder: (_, i) => children[i],
    ),
  );
}

/// Riverpod 3 retries failed providers and reports them as "loading with an
/// error". This shows the error straight away instead of an endless skeleton.
extension AsyncUi<T> on AsyncValue<T> {
  R ui<R>({
    required R Function() loading,
    required R Function(Object error, StackTrace stack) error,
    required R Function(T data) data,
  }) {
    if (hasValue) return data(requireValue);
    if (hasError) return error(this.error!, stackTrace ?? StackTrace.empty);
    return loading();
  }
}
