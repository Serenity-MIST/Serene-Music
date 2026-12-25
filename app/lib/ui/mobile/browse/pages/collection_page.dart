/// Album, playlist, mix and similar song-list pages share one layout:
/// cover header, play / shuffle / save / download, then the song rows.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/desktop/device_word.dart';
import '../async_view.dart' show PageLoading;
import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../../../core/player/player_providers.dart'
    show trackPreparerProvider;
import '../actions.dart';
import '../collection_actions.dart';
import '../download_activity.dart';
import '../feature_providers.dart';
import '../list_tools.dart';
import '../selection/selection.dart' show SongSelectScope, selectionProvider;
import '../features/genre_chips.dart';
import '../features/home_extras.dart';
import '../features/smart_playlist_page.dart' show openEditSmartPlaylist;
import '../swipe_row.dart';
import 'list_search_bar.dart';
import '../motion/collapsing_header.dart' show CollapsingPage;
import 'artist/artist_parts.dart' show TopRoundButton;
import '../data.dart' show DownloadCount;
import '../helpers.dart';
import '../nav.dart' show pushFocused;
import '../origin_line.dart';
import '../playlist_cover.dart';
import '../providers.dart';
import '../row_list.dart';
import '../../extras/share/share.dart';
import '../widgets.dart';
import 'edit_playlist_page.dart';
import 'playlist/cover_picker.dart';

class CollectionView extends ConsumerWidget {
  const CollectionView({
    super.key,
    required this.title,
    required this.seed,
    required this.tracks,
    required this.ctx,
    this.subtitle,
    this.description,
    this.coverUrl,
    this.saved,
    this.onToggleSaved,
    this.savedLabels = const ('Save', 'Saved'),
    this.onDownload,
    this.footer,
    this.shareTarget,
  });

  final String title;

  /// Id used to pick the placeholder gradient.
  final String seed;
  final List<Track> tracks;
  final PlayContext ctx;
  final String? subtitle;
  final String? description;
  final String? coverUrl;

  /// Null hides the save button.
  final bool? saved;
  final VoidCallback? onToggleSaved;
  final (String, String) savedLabels;

  /// Null hides the download button.
  final Future<void> Function(BuildContext context, WidgetRef ref)? onDownload;
  final Widget? footer;

  /// Null hides the share button.
  final ShareTarget? shareTarget;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final gradient = gradientFor(seed);
    final allDownloaded =
        tracks.isNotEmpty &&
        tracks.every((t) => dl.contains(t.id) || t.isLocal);
    final canPlay = tracks.any((t) => trackPlayable(t, dl, offline));
    final shown = filterTracks(
      tracks,
      ref.watch(listSearchProvider('collection-$seed')),
    );

    return PageFrame(
      tint: tintFor(gradient),
      child: CollapsingPage(
        title: title,
        leading: _backButton(context),
        builder: (context, scroll, titleKey, barH) => RowListView(
        controller: scroll,
        padding: EdgeInsets.only(bottom: dp(40)),
        head: [
          SizedBox(height: barH),
          SizedBox(height: dp(20)),
          Center(
            child: CoverArt(
              image: imageFor(coverUrl),
              gradient: gradient,
              size: dp(440),
              shadow: true,
            ),
          ),
          SizedBox(height: dp(40)),
          Padding(
            key: titleKey,
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: Column(
              children: [
                SereneMarquee(
                  title,
                  textAlign: TextAlign.center,
                  style: SereneType.title,
                ),
                if (description != null && description!.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: dp(8)),
                    child: Text(
                      description!,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: SereneType.meta,
                    ),
                  ),
                if (subtitle != null)
                  Padding(
                    padding: EdgeInsets.only(top: dp(8)),
                    child: Text(
                      subtitle!,
                      textAlign: TextAlign.center,
                      style: SereneType.meta,
                    ),
                  ),
              ],
            ),
          ),
          SizedBox(height: dp(36)),
          CollectionActionRow(
            onPlay: canPlay
                ? () => playCollection(context, ref, tracks: tracks, ctx: ctx)
                : null,
            onShuffle: canPlay
                ? () => playCollection(
                    context,
                    ref,
                    tracks: tracks,
                    ctx: ctx,
                    shuffle: true,
                  )
                : null,
            rounds: [
              if (saved != null)
                CollectionRound(
                  icon: saved! ? SereneIcons.check : SereneIcons.plus,
                  amber: saved!,
                  tooltip: saved! ? savedLabels.$2 : savedLabels.$1,
                  onPressed: onToggleSaved,
                ),
              if (shareTarget != null)
                CollectionRound(
                  icon: SereneIcons.share,
                  tooltip: 'Share',
                  onPressed: () =>
                      showShareSheet(context, target: shareTarget!),
                ),
              if (onDownload != null && !offline)
                CollectionRound(
                  icon: allDownloaded
                      ? SereneIcons.downloadedArrow
                      : SereneIcons.download,
                  amber: allDownloaded,
                  tooltip: allDownloaded ? 'Downloaded' : 'Download',
                  onPressed: allDownloaded
                      ? null
                      : () => onDownload!(context, ref),
                ),
            ],
          ),
          SizedBox(height: dp(40)),
          if (tracks.isNotEmpty) ...[
            InListSearch(listKey: 'collection-$seed'),
            SizedBox(height: dp(20)),
          ],
          if (tracks.isEmpty)
            const EmptyState(
              title: 'No songs yet',
              message: 'Songs you add will show up here.',
            )
          else if (shown.isEmpty)
            const NoListMatches(),
        ],
        count: shown.length,
        prototype: RowListView.songPrototype(),
        row: (context, i) => SwipeSongRow(
                track: shown[i],
                child: BrowseTrackRow(
                  key: ValueKey('${shown[i].id}-$i'),
                  track: shown[i],
                  onPlay: () => playCollection(
                    context,
                    ref,
                    tracks: shown,
                    ctx: ctx,
                    start: shown[i],
                  ),
                ),
              ),
        tail: [?footer],
        ),
      ),
    );
  }
}

/// The round Back button of a collection page's top bar (an empty box of the same size on a root page).
Widget _backButton(BuildContext context) => Navigator.canPop(context)
    ? TopRoundButton(icon: SereneIcons.back, tooltip: 'Back', onTap: () => Navigator.maybePop(context))
    : SizedBox(width: SereneSpace.roundBtn, height: SereneSpace.roundBtn);

/// Wraps a loading, error or empty state with a back button.
class PageShell extends StatelessWidget {
  const PageShell({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => PageFrame(
    child: Column(
      children: [
        SizedBox(height: dp(30)),
        PageHeader(
          title: '',
          onBack: Navigator.canPop(context)
              ? () => Navigator.maybePop(context)
              : null,
        ),
        Expanded(child: child),
      ],
    ),
  );
}

/// Playlist, mix and remote playlist pages (boards 03 and 05). Two looks of one
/// page: while some songs are still streaming it is the board 05 page (260 cover,
/// "Get all" capsule); once every song is on the phone it is the board 03 page
/// (300 cover with the pencil disc, description, amber download disc, kept switch).
class PlaylistLayout extends ConsumerWidget {
  const PlaylistLayout({
    super.key,
    required this.id,
    required this.title,
    required this.tracks,
    required this.ctx,
    required this.subtitle,
    this.description,
    this.coverUrl,
    this.saved,
    this.onToggleSaved,
    this.savedLabels = const ('Save', 'Saved'),
    this.onDownload,
    this.shareTarget,
    this.onEdit,
    this.onChangeCover,
    this.onMoveToFolder,
    this.onDelete,
    this.keptBy,
    this.hiddenIds = const <String>{},
    this.skippable = false,
    this.smart = false,
    this.onEditRules,
    this.genreChips = false,
  });

  /// Playlist, mix or remote id: the cover hero tag and the download counts key.
  final String id;
  final String title;
  final List<Track> tracks;
  final PlayContext ctx;
  final String subtitle;
  final String? description;
  final String? coverUrl;

  /// Null shows "add these songs to a playlist" instead of save.
  final bool? saved;
  final VoidCallback? onToggleSaved;
  final (String, String) savedLabels;

  /// Null hides every download control.
  final Future<void> Function(BuildContext context, WidgetRef ref)? onDownload;
  final ShareTarget? shareTarget;

  /// Opens Edit playlist (pencil disc and the more menu). Null: not editable.
  final VoidCallback? onEdit;

  /// Change cover and Move to folder in the more menu. Null: not offered.
  final VoidCallback? onChangeCover;
  final VoidCallback? onMoveToFolder;

  /// Delete playlist, last in the more menu. Null: not offered.
  final VoidCallback? onDelete;

  /// Why everything is kept: "Smart downloads" or "hand". Unknown: "on this phone".
  final String? keptBy;

  /// Songs hidden by the user: shown in place, greyed and tagged.
  final Set<String> hiddenIds;

  /// Hidden by itself, or by an artist who is blocked.
  bool _isHidden(Track t) => hiddenIds.contains(t.id) || t.artists.any((a) => hiddenIds.contains(a.artistId));

  /// A real playlist: songs can be skipped in it (menu item, greyed rows).
  final bool skippable;

  /// A smart playlist: shows its rules tag; [onEditRules] opens the editor.
  final bool smart;
  final VoidCallback? onEditRules;

  /// Mix pages: genre chips that make a 30-song mix of one genre.
  final bool genreChips;

  void _more(BuildContext context, WidgetRef ref) {
    showSereneSheet<void>(
      context,
      builder: (c) => SheetScaffold(
        title: title,
        scrollable: true,
        child: SettingsGroup(
          children: [
            if (onEdit != null)
              NavRow(
                grouped: true,
                chevron: false,
                icon: SereneIcons.edit,
                title: 'Edit playlist',
                onTap: () {
                  Navigator.pop(c);
                  onEdit!();
                },
              ),
            if (onChangeCover != null)
              NavRow(
                grouped: true,
                chevron: false,
                icon: SereneIcons.camera,
                title: 'Change cover',
                onTap: () {
                  Navigator.pop(c);
                  onChangeCover!();
                },
              ),
            if (onMoveToFolder != null)
              NavRow(
                grouped: true,
                chevron: false,
                icon: SereneIcons.folder,
                title: 'Move to folder',
                onTap: () {
                  Navigator.pop(c);
                  onMoveToFolder!();
                },
              ),
            if (shareTarget != null)
              NavRow(
                grouped: true,
                chevron: false,
                icon: SereneIcons.share,
                title: 'Share',
                onTap: () {
                  Navigator.pop(c);
                  showShareSheet(context, target: shareTarget!);
                },
              ),
            if (onDelete != null)
              NavRow(
                grouped: true,
                chevron: false,
                icon: SereneIcons.close,
                title: 'Delete playlist',
                onTap: () {
                  Navigator.pop(c);
                  onDelete!();
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final counts = ref.watch(downloadCountsProvider).value;
    final onPhoneHere = tracks
        .where((t) => dl.contains(t.id) || t.isLocal)
        .length;
    final count = counts?[id] ?? DownloadCount(onPhoneHere, tracks.length);
    final kept = count.all;
    final canPlay = tracks.any((t) => trackPlayable(t, dl, offline));
    final shown = filterTracks(
      tracks,
      ref.watch(listSearchProvider('playlist-$id')),
    );
    final skippedIds = skippable
        ? (ref.watch(skippedInPlaylistProvider(id)).value ?? const <String>{})
        : const <String>{};
    final cover = coverFor(coverUrl, id);
    final coverSize = kept ? 300.0 : 260.0;
    final showDesc = kept && description != null && description!.isNotEmpty;
    final hasCapsule = onDownload != null && count.total > 0;

    Widget art = CoverHero(
      id: id,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: SereneColors.shadow.withValues(alpha: 0.45),
              offset: Offset(0, dp(30)),
              blurRadius: dp(70),
            ),
          ],
        ),
        child: PlaylistCover(id: id, coverUrl: coverUrl, size: dp(coverSize)),
      ),
    );
    if (kept && onEdit != null) {
      art = SizedBox(
        width: dp(coverSize),
        height: dp(coverSize),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            art,
            Positioned(
              right: 0,
              bottom: dp(6),
              child: Semantics(
                button: true,
                label: 'Edit playlist',
                child: GestureDetector(
                  onTap: onEdit,
                  child: Container(
                    width: dp(84),
                    height: dp(84),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: SereneColors.ink,
                      boxShadow: [
                        BoxShadow(
                          color: SereneColors.ground,
                          spreadRadius: dp(8),
                        ),
                      ],
                    ),
                    child: SereneIcon(
                      SereneIcons.edit,
                      size: dp(40),
                      color: SereneColors.ground,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    return PageFrame(
      tint: tintFor(cover),
      child: CollapsingPage(
        title: title,
        leading: _backButton(context),
        trailing: (onEdit != null || shareTarget != null || onMoveToFolder != null)
            ? TopRoundButton(icon: SereneIcons.moreHorizontal, tooltip: 'More', onTap: () => _more(context, ref))
            : null,
        builder: (context, scroll, titleKey, barH) => RowListView(
            controller: scroll,
            padding: EdgeInsets.only(top: barH + dp(8), bottom: dp(40)),
            head: [
              Center(child: art),
              SizedBox(height: dp(kept ? 24 : 22)),
              Padding(
                key: titleKey,
                padding: const EdgeInsets.symmetric(
                  horizontal: SereneSpace.gutter,
                ),
                child: Text(
                  title,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: SereneType.title,
                ),
              ),
              if (showDesc)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    SereneSpace.gutter,
                    dp(6),
                    SereneSpace.gutter,
                    0,
                  ),
                  child: Text(
                    description!,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.meta.copyWith(color: SereneColors.ink),
                  ),
                ),
              Padding(
                padding: EdgeInsets.fromLTRB(
                  SereneSpace.gutter,
                  dp(showDesc ? 4 : 6),
                  SereneSpace.gutter,
                  0,
                ),
                child: Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: SereneType.meta,
                ),
              ),
              PlaylistOriginLine(playlistId: id),
              if (smart)
                Padding(
                  padding: EdgeInsets.only(top: dp(14)),
                  child: Center(
                    child: SereneTag(
                      'Smart playlist · rules',
                      icon: SereneIcons.sparkles,
                      onTap: onEditRules,
                    ),
                  ),
                ),
              SizedBox(height: dp(kept ? 28 : 26)),
              CollectionActionRow(
                onPlay: canPlay
                    ? () =>
                          playCollection(context, ref, tracks: tracks, ctx: ctx)
                    : null,
                onShuffle: canPlay
                    ? () => playCollection(
                        context,
                        ref,
                        tracks: tracks,
                        ctx: ctx,
                        shuffle: true,
                      )
                    : null,
                rounds: [
                  if (saved != null)
                    CollectionRound(
                      icon: saved! ? SereneIcons.check : SereneIcons.plus,
                      amber: saved!,
                      tooltip: saved! ? savedLabels.$2 : savedLabels.$1,
                      onPressed: onToggleSaved,
                    )
                  else
                    CollectionRound(
                      icon: SereneIcons.plus,
                      tooltip: 'Add to a playlist',
                      onPressed: () => showAddToPlaylist(context, ref, [
                        for (final t in tracks) t.id,
                      ]),
                    ),
                  if (kept && hasCapsule)
                    const CollectionRound(
                      icon: SereneIcons.download,
                      amber: true,
                      tooltip: 'Downloaded',
                      onPressed: null,
                    ),
                ],
              ),
              if (hasCapsule) ...[
                SizedBox(height: dp(26)),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: SereneSpace.gutter,
                  ),
                  child: _DownloadCapsule(
                    count: count,
                    offline: offline,
                    keptBy: keptBy,
                    onGetAll: offline ? null : () => onDownload!(context, ref),
                    onRemove: tracks.every((t) => t.isLocal) ? null : () => _removeDownloads(context, ref, tracks),
                  ),
                ),
              ],
              SizedBox(height: dp(12)),
              if (genreChips) GenreChips(tracks: tracks),
              if (tracks.isNotEmpty) ...[
                InListSearch(listKey: 'playlist-$id'),
                SizedBox(height: dp(16)),
              ],
              if (tracks.isEmpty)
                const EmptyState(
                  title: 'No songs yet',
                  message: 'Songs you add will show up here.',
                )
              else if (shown.isEmpty)
                const NoListMatches(),
            ],
            count: shown.length,
            prototype: RowListView.songPrototype(),
            row: (context, i) => Padding(
                    key: ValueKey('${shown[i].id}-$i'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: SereneSpace.gutter,
                    ),
                    child: _isHidden(shown[i])
                        ? _HiddenRow(shown[i])
                        : SwipeSongRow(
                            track: shown[i],
                            child: _PlaylistRow(
                              track: shown[i],
                              showMarks: !kept,
                              playlistId: skippable ? id : null,
                              skipped: skippedIds.contains(shown[i].id),
                              onPlay: () => playCollection(
                                context,
                                ref,
                                tracks: shown,
                                ctx: ctx,
                                start: shown[i],
                              ),
                            ),
                          ),
                  ),
          ),
      ),
    );
  }
}

/// Takes a list's songs off the phone, after asking.
Future<void> _removeDownloads(BuildContext context, WidgetRef ref, List<Track> tracks) async {
  final all = ProviderScope.containerOf(context, listen: false);
  final ids = [for (final t in tracks) if (!t.isLocal) t.id];
  final ok = await showSereneSheet<bool>(
    context,
    builder: (c) => SereneDialogScaffold(
      title: 'Remove the downloads?',
      subtitle: 'These ${sereneCount(ids.length, 'song')} leave this phone, also from other lists they are in. The playlist stays.',
      centered: false,
      actions: [
        SereneDialogAction('Remove', () => Navigator.pop(c, true)),
        SereneDialogAction('Keep them', () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
      ],
    ),
  );
  if (ok != true) return;
  try {
    await all.read(browseDataProvider).removeDownloads(ids);
    if (context.mounted) showSereneMessage(context, 'Removed from this phone');
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't remove all of them.");
  }
  all.invalidate(downloadedIdsProvider);
  all.invalidate(downloadCountsProvider);
}

/// The download state pill: how much is on the phone, and how it is kept.
class _DownloadCapsule extends StatelessWidget {
  const _DownloadCapsule({
    required this.count,
    required this.offline,
    required this.keptBy,
    required this.onGetAll,
    required this.onRemove,
  });
  final DownloadCount count;
  final bool offline;
  final String? keptBy;
  final VoidCallback? onGetAll;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final all = count.all;
    final title = count.any
        ? 'Downloaded · ${count.onPhone} of ${count.total}'
        : 'Not on this $deviceWord yet';
    final sub = all
        ? 'Kept ${keptBy == null ? 'on this phone' : 'by $keptBy'}'
        : offline
        ? (count.any
              ? 'Offline · the other ${count.total - count.onPhone} are skipped'
              : 'Offline · nothing here can play')
        : (count.any ? 'Plays offline as is' : 'Streams until you download');
    final getAll = !all && !offline;
    return Container(
      constraints: BoxConstraints(
        minHeight: SereneFit.realDp(context, SereneSizes.pillButton),
      ),
      alignment: Alignment.center,
      padding: EdgeInsets.fromLTRB(
        dp(all ? 40 : 30),
        0,
        dp(
          all
              ? 30
              : getAll
              ? 13
              : 40,
        ),
        0,
      ),
      decoration: const BoxDecoration(
        color: SereneColors.surface,
        borderRadius: SereneRadii.pill,
      ),
      child: Row(
        children: [
          if (all)
            SereneIcon(
              SereneIcons.download,
              size: dp(44),
              color: SereneColors.amber,
            )
          else
            DownloadedMark(size: dp(56)),
          SizedBox(width: dp(22)),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SereneMarquee(
                  title,
                  style: SereneType.rowStrong.copyWith(fontSize: dp(32)),
                ),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SereneType.meta.copyWith(fontSize: dp(28)),
                ),
              ],
            ),
          ),
          if (all)
            SereneSwitch(value: true, onChanged: onRemove == null ? null : (_) => onRemove!())
          else if (getAll)
            SecondaryButton(
              label: 'Get all ${count.total}',
              small: true,
              color: SereneColors.surface2,
              onPressed: onGetAll,
            ),
        ],
      ),
    );
  }
}

/// A song row of the playlist page. Once every song is on the phone the rows
/// drop their arrow marks (board 03): the capsule already says so.
class _PlaylistRow extends ConsumerWidget {
  const _PlaylistRow({
    required this.track,
    required this.showMarks,
    required this.onPlay,
    this.playlistId,
    this.skipped = false,
  });
  final Track track;
  final bool showMarks;
  final VoidCallback onPlay;

  /// Set on a real playlist: the menu then offers "Skip in this playlist".
  final String? playlistId;

  /// Skipped in this playlist: greyed, still in the list, not played.
  final bool skipped;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final isDl = dl.contains(track.id);
    final mark = downloadMarkFor(ref, track.id, isDl);
    final playable = trackPlayable(track, dl, offline);
    final playing = ref.watch(nowPlayingIdProvider) == track.id;
    final animate =
        ref.watch(isPlayingProvider) &&
        !MediaQuery.disableAnimationsOf(context);
    final canSelect = SongSelectScope.maybeOf(context) != null;
    final row = GestureDetector(
      onLongPress: () => showTrackMore(
        context,
        ref,
        track,
        downloaded: isDl,
        offline: offline,
        playlistId: playlistId,
        onSelect: canSelect
            ? () {
                SereneHaptics.toggle();
                ref.read(selectionProvider.notifier).toggle(track.id);
              }
            : null,
      ),
      child: TrackRow(
        title: track.title,
        artist: skipped
            ? '${track.artistDisplay} · skipped here'
            : track.artistDisplay,
        coverImage: imageFor(track.artworkUrl),
        coverGradient: coverFor(track.artworkUrl, track.albumId ?? track.id),
        duration: durationText(track.durationMs),
        downloaded: isDl && showMarks,
        downloadStatus: showMarks ? mark.status : null,
        downloadProgress: showMarks ? mark.progress : null,
        unavailableOffline: !playable,
        nowPlaying: playing,
        isPlayingAnimation: animate,
        compact: true,
        onTap: onPlay,
        onPressDown: playable
            ? () => ref.read(trackPreparerProvider).touch(track.id)
            : null,
      ),
    );
    return skipped ? Opacity(opacity: 0.42, child: row) : row;
  }
}

/// A song the user hid: stays in place at 42%, greyed and tagged.
class _HiddenRow extends StatelessWidget {
  const _HiddenRow(this.track);
  final Track track;
  @override
  Widget build(BuildContext context) => Opacity(
    opacity: 0.42,
    child: MediaRow(
      compact: true,
      title: track.title,
      subtitle: track.artistDisplay,
      cover: CoverArt(
        image: imageFor(track.artworkUrl),
        gradient: coverFor(track.artworkUrl, track.albumId ?? track.id),
        size: dp(88),
        grey: true,
      ),
      trailing: const SereneTag(
        'Hidden',
        icon: SereneIcons.eyeOffAlt,
        small: true,
      ),
    ),
  );
}

class PlaylistPageView extends ConsumerWidget {
  const PlaylistPageView(this.id, {super.key, this.keptBy, this.hiddenIds});
  final String id;

  /// "Smart downloads" or "hand" (shown when every song is kept). Null: worked
  /// out from which downloads Smart downloads keeps.
  final String? keptBy;

  /// Hidden songs; null: the user's hidden list.
  final Set<String>? hiddenIds;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(playlistProvider(id));
    final t = ref.watch(playlistTracksProvider(id));
    void retry() {
      ref.invalidate(playlistProvider(id));
      ref.invalidate(playlistTracksProvider(id));
    }

    if (p.hasError || t.hasError) {
      return PageShell(
        child: ErrorState(
          title: "Couldn't load this playlist",
          message: 'Something went wrong talking to the core. Try again in a moment.',
          onRetry: retry,
        ),
      );
    }
    if (!p.hasValue || !t.hasValue) {
      return const PageShell(child: PageLoading());
    }
    final pl = p.value;
    if (pl == null) {
      return const PageShell(
        child: EmptyState(
          title: 'Playlist not found',
          message: 'It may have been deleted.',
        ),
      );
    }
    final rules = ref.watch(smartRulesProvider(id)).value;
    final isSmart = rules != null;
    final tracks =
        (isSmart ? ref.watch(smartTracksProvider(id)).value : null) ?? t.value!;
    final hidden =
        hiddenIds ??
        ref.watch(hiddenTrackIdsProvider).value ??
        const <String>{};
    var kept = keptBy;
    if (kept == null && tracks.isNotEmpty) {
      final smart = ref.watch(smartDownloadedIdsProvider).value;
      if (smart != null) {
        final n = tracks.where((x) => smart.contains(x.id)).length;
        kept = n == tracks.length
            ? 'Smart downloads'
            : (n == 0 ? 'hand' : null);
      }
    }
    return PlaylistLayout(
      id: pl.id,
      title: pl.name,
      description: pl.description,
      coverUrl: pl.coverUrl,
      subtitle: isSmart
          ? 'smart · ${sereneCount(tracks.length, 'song')}'
          : 'by you · ${sereneCount(pl.trackCount, 'song')} · ${sereneLength(Duration(milliseconds: pl.totalDurationMs.toInt()))}',
      tracks: tracks,
      ctx: PlayContext(
        contextType: ContextType.playlist,
        contextId: pl.id,
        title: pl.name,
      ),
      shareTarget: ShareTarget.playlist(pl),
      keptBy: kept,
      hiddenIds: hidden,
      skippable: !isSmart,
      smart: isSmart,
      onEditRules: isSmart ? () => openEditSmartPlaylist(context, pl.id) : null,
      onEdit: () => pushFocused(context, EditPlaylistPage(pl.id)),
      onChangeCover: () =>
          showCoverPicker(context, playlistId: pl.id, current: pl.coverUrl),
      onMoveToFolder: () => askMoveToFolder(context, ref, pl),
      onDelete: () => confirmDeletePlaylist(
        context,
        ref,
        pl,
        onDeleted: () => Navigator.of(context).maybePop(),
      ),
      onDownload: (c, r) => runDownload(
        c,
        r,
        (m) => r.read(browseDataProvider).downloadPlaylist(pl.id, m),
      ),
    );
  }
}

/// Move to folder: the folders plus "No folder". Browse refreshes after.
Future<void> askMoveToFolder(
  BuildContext context,
  WidgetRef ref,
  Playlist pl,
) async {
  final List<Folder> folders;
  try {
    folders = await ref.read(browseDataProvider).folders();
  } catch (_) {
    if (context.mounted) showToast(context, "Couldn't load your folders.");
    return;
  }
  if (!context.mounted) return;
  Future<void> move(BuildContext sheet, String? folderId) async {
    Navigator.pop(sheet);
    try {
      await ref.read(browseDataProvider).movePlaylistToFolder(pl.id, folderId);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
    } catch (_) {
      if (context.mounted) showToast(context, "Couldn't move the playlist.");
    }
  }

  await showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: 'Move to folder',
      scrollable: true,
      child: SettingsGroup(
        children: [
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.folder,
            title: 'No folder',
            subtitle: pl.folderId == null ? 'Now' : null,
            onTap: () => move(c, null),
          ),
          for (final f in folders)
            NavRow(
              grouped: true,
              chevron: false,
              icon: SereneIcons.folder,
              title: f.name,
              subtitle: pl.folderId == f.id ? 'Now' : null,
              onTap: () => move(c, f.id),
            ),
        ],
      ),
    ),
  );
}

/// A mix opens as a playlist-style page.
class MixPageView extends ConsumerWidget {
  const MixPageView(this.id, {super.key});
  final String id;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(mixProvider(id));
    return m.ui(
      loading: () => const PageShell(child: PageLoading()),
      error: (_, _) => PageShell(
        child: ErrorState(
          title: "Couldn't load this mix",
          message: 'Something went wrong talking to the core. Try again in a moment.',
          onRetry: () => ref.invalidate(mixProvider(id)),
        ),
      ),
      data: (mix) {
        if (mix == null) {
          return const PageShell(
            child: EmptyState(
              title: 'Mix not found',
              message: 'It may have been refreshed.',
            ),
          );
        }
        return PlaylistLayout(
          id: mix.id,
          title: mix.title,
          coverUrl: mix.artworkUrls.firstOrNull,
          subtitle: mix.subtitle ?? sereneCount(mix.tracks.length, 'song'),
          tracks: mix.tracks,
          genreChips: true,
          ctx: PlayContext(
            contextType: ContextType.mix,
            contextId: mix.id,
            title: mix.title,
          ),
          onDownload: (c, r) => runDownload(
            c,
            r,
            (m) => r.read(browseDataProvider).downloadTracks([
              for (final t in mix.tracks) t.id,
            ], m),
          ),
        );
      },
    );
  }
}

/// A search result playlist from a source: shown from the data already in hand.
class RemotePlaylistPageView extends ConsumerStatefulWidget {
  const RemotePlaylistPageView(this.playlist, {super.key});
  final RemotePlaylist playlist;
  @override
  ConsumerState<RemotePlaylistPageView> createState() => _RemotePlaylistPageViewState();
}

/// Playlists saved from a source since the app started, so a second tap (also
/// after opening it again) can't make a second copy.
final _savedRemote = <String>{};

class _RemotePlaylistPageViewState extends ConsumerState<RemotePlaylistPageView> {
  RemotePlaylist get playlist => widget.playlist;
  String get _key => '${playlist.pluginId}|${playlist.providerRef}';
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    if (_savedRemote.contains(_key)) return showToast(context, 'Already in your library');
    setState(() => _saving = true);
    final all = ProviderScope.containerOf(context, listen: false);
    try {
      await all.read(browseDataProvider).saveRemotePlaylist(playlist);
      _savedRemote.add(_key);
      all.invalidate(playlistsProvider);
      all.invalidate(libraryProvider);
      if (mounted) showToast(context, 'Saved to your library');
    } catch (_) {
      if (mounted) showToast(context, "Couldn't save it.");
    }
    if (mounted) setState(() => _saving = false);
  }

  @override
  Widget build(BuildContext context) => PlaylistLayout(
    id: playlist.providerRef,
    title: playlist.title,
    description: playlist.description,
    coverUrl: playlist.artworkUrl,
    subtitle: [
      if (playlist.owner != null) 'by ${playlist.owner}',
      sereneCount(playlist.trackCount ?? playlist.tracks.length, 'song'),
    ].join(' · '),
    tracks: playlist.tracks,
    ctx: PlayContext(contextType: ContextType.search, title: playlist.title),
    saved: _savedRemote.contains(_key),
    savedLabels: const ('Save to library', 'Saved'),
    onToggleSaved: _save,
  );
}
