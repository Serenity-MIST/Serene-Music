/// Shared Browse widgets: page frame, async states, track rows.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'async_view.dart';
import 'helpers.dart';
import 'nav.dart' show openTrackArtist;
import '../../../core/player/player_providers.dart' show trackPreparerProvider;
import 'providers.dart';
import 'selection/selection.dart';
import 'selection/selection_tray.dart';
import 'shelf.dart';
import 'motion/collapsing_header.dart' show PageBackdrop;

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
    final selecting = ref.watch(selectingProvider);
    return PopScope(
      // Back leaves select mode first (plan #22).
      canPop: !selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) ref.read(selectionProvider.notifier).clear();
      },
      child: Material(
      color: SereneColors.ground,
      child: TweenAnimationBuilder<Color?>(
        tween: ColorTween(end: t),
        duration: SereneMotion.colour,
        curve: SereneMotion.power2InOut,
        builder: (_, c, child) {
          // A PC page is flat: no tint behind part of the window.
          if (isDesktop) return ColoredBox(color: PcOnWash.ground(context), child: child);
          final fade = full ? SereneColors.tintBg(c ?? t) : SereneColors.tintTop(c ?? t);
          return DecoratedBox(
            decoration: BoxDecoration(gradient: fade),
            child: PageBackdrop(gradient: fade, child: child!),
          );
        },
        child: SafeArea(
          bottom: false,
          // While songs are picked the tray sits under the page (not over it), so the list ends
          // above it and every row, the last included, can scroll clear of it.
          child: Column(children: [
            Expanded(child: child),
            const SelectionTray(),
          ]),
        ),
      ),
    ));
  }
}

/// The data, with the 300 / 300 loading rule while it loads and a calm "Couldn't load ·
/// Try again" pill if it fails. A thin wrapper on [SereneAsyncView]; new code can call
/// that directly. ([errorTitle] is kept for old callers and no longer shown.)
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
  Widget build(BuildContext context) => SereneAsyncView<T>(value: value, builder: builder, onRetry: onRetry);
}

/// A song row wired to likes, offline greying and the more sheet. It does not say what is
/// downloaded: Serene is for playing (asked by the user, 26 Dec 2026). Offline, songs that
/// can't play are grey.
class BrowseTrackRow extends ConsumerWidget {
  const BrowseTrackRow({
    super.key,
    required this.track,
    required this.onPlay,
    this.rank,
    this.subtitle,
    this.onSubtitle,
    this.trailingText,
    this.compact = true,
  });
  final Track track;
  final VoidCallback onPlay;
  final int? rank;

  /// Second line; defaults to the artist ("Song · Mara Ellis" in Search, the album on Artist).
  final String? subtitle;

  /// What tapping the second line does; null opens the artist.
  final VoidCallback? onSubtitle;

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
    final animate = ref.watch(isPlayingProvider) && !MediaQuery.disableAnimationsOf(context);
    // The mockups show no heart or more button on rows: long-press opens the more sheet.
    return SereneHintTarget(id: 'row.hold', text: 'Hold a song for its menu. Swipe right to queue, left to like.', child: GestureDetector(
      onLongPress: () => songLongPress(context, ref, track, downloaded: isDl, offline: offline),
      child: TrackRow(
        title: track.title,
        artist: subtitle ?? track.artistDisplay,
        coverImage: imageForSize(context, track.artworkUrl, 96),
        coverGradient: coverFor(track.artworkUrl, track.albumId ?? track.id),
        duration: trailingText ?? formatDuration(track.durationMs),
        unavailableOffline: !playable,
        nowPlaying: playing,
        isPlayingAnimation: animate,
        compact: compact,
        rank: rank,
        onTap: onPlay,
        // A finger down gets the song ready before the tap finishes.
        onPressDown: playable ? () => ref.read(trackPreparerProvider).touch(track.id) : null,
        onArtistTap: onSubtitle ?? (track.artists.isNotEmpty ? () => openTrackArtist(context, track) : null),
      ),
    ));
  }
}

/// The small amber equaliser that marks what you are playing from. Animates
/// while playing; still when paused or when the phone asks for reduced motion.
class PlayingMark extends ConsumerWidget {
  const PlayingMark({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playing = ref.watch(isPlayingProvider) && !MediaQuery.disableAnimationsOf(context);
    return NowPlayingBars(animate: playing);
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
    child: ShelfFade(child: ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      itemCount: children.length,
      separatorBuilder: (_, _) => SizedBox(width: dp(30)),
      itemBuilder: (_, i) => children[i],
    )),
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
