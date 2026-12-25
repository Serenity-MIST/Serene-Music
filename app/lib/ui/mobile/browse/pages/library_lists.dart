/// Liked songs, downloaded songs and folder contents. No mockup exists for these:
/// they follow the Playlist page style (back round button, centred cover,
/// compact rows).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/desktop/device_word.dart';
import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../actions.dart';
import '../async_view.dart';
import '../feature_providers.dart';
import '../list_tools.dart';
import '../swipe_row.dart';
import 'list_search_bar.dart';
import '../helpers.dart';
import '../nav.dart';
import '../playlist_cover.dart';
import '../providers.dart';
import '../rise_once.dart';
import '../row_list.dart';
import '../widgets.dart';
import 'search_page.dart';
import 'library/library_parts.dart';
import 'library/list_header.dart';
import '../motion/collapsing_header.dart' show CollapsingPage;
import 'artist/artist_parts.dart' show TopRoundButton;

/// Header, then one compact song row each. Shared by Liked and Downloaded.
class _SongsPage extends ConsumerStatefulWidget {
  const _SongsPage({
    required this.emptyMessage,
    required this.title,
    required this.meta,
    required this.cover,
    required this.tracks,
    required this.ctx,
    required this.listKey,
    this.canSaveAsPlaylist = false,
  });
  final String listKey;
  final bool canSaveAsPlaylist;
  final String emptyMessage;
  final String title;
  final String meta;
  final Widget cover;
  final List<Track> tracks;
  final PlayContext ctx;

  @override
  ConsumerState<_SongsPage> createState() => _SongsPageState();
}

class _SongsPageState extends ConsumerState<_SongsPage> {
  /// The first screenful of rows arrives with the stagger, once.
  final _rise = RiseOnce();

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final tracks = w.tracks;
    final title = w.title;
    final listKey = w.listKey;
    final ctx = w.ctx;
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final canPlay = tracks.any((t) => trackPlayable(t, dl, offline));
    final query = ref.watch(listSearchProvider(listKey));
    final shown = filterTracks(tracks, query);
    return CollapsingPage(
      title: title,
      leading: _backButton(context),
      builder: (context, scroll, titleKey, barH) => RowListView(
      controller: scroll,
      padding: EdgeInsets.only(top: barH + dp(8), bottom: dp(40)),
      head: [
        ListHeader(
          titleKey: titleKey,
          showBack: false,
          cover: w.cover,
          title: title,
          meta: w.meta,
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
        ),
        if (tracks.isNotEmpty) ...[
          InListSearch(listKey: listKey),
          if (w.canSaveAsPlaylist) ...[
            SizedBox(height: dp(20)),
            SaveAsPlaylistButton(
              tracks: shown,
              suggestedName: (query ?? '').trim().isEmpty
                  ? title
                  : '$title: ${query!.trim()}',
            ),
          ],
          SizedBox(height: dp(20)),
        ],
        if (tracks.isEmpty)
          SereneEmptyState(
            message: w.emptyMessage,
            actionLabel: 'Find songs',
            onAction: () => pushBrowse(context, const SearchPage()),
          )
        else if (shown.isEmpty)
          NoListMatches(
            onClear: ref.read(listSearchProvider(listKey).notifier).close,
          ),
      ],
      count: shown.length,
      prototype: RowListView.songPrototype(),
      row: (context, i) => _rise.item(
              i,
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: SereneSpace.gutter,
                ),
                child: SwipeSongRow(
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
              ),
            ),
      ),
    );
  }
}

/// The round Back button of a top bar (an empty box of the same size on a root page).
Widget _backButton(BuildContext context) => Navigator.canPop(context)
    ? TopRoundButton(icon: SereneIcons.back, tooltip: 'Back', onTap: () => Navigator.maybePop(context))
    : SizedBox(width: SereneSpace.roundBtn, height: SereneSpace.roundBtn);

class LikedSongsPage extends ConsumerWidget {
  const LikedSongsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(likedTracksProvider);
    return PageFrame(
      child: SereneAsyncView<List<Track>>(
        value: t,
        failedLabel: 'Couldn’t load your liked songs · Try again',
        onRetry: () => ref.invalidate(likedTracksProvider),
        builder: (tracks) => _SongsPage(
          emptyMessage: 'No liked songs yet. $tapWordFirst the heart on one you love.',
          title: 'Liked Songs',
          meta: sereneCount(tracks.length, 'song'),
          cover: CoverArt(
            gradient: SereneCovers.liked,
            size: dp(260),
            child: SereneIcon(
              SereneIcons.heartCover,
              size: dp(104),
              color: SereneColors.ink,
            ),
          ),
          tracks: tracks,
          listKey: 'liked',
          canSaveAsPlaylist: true,
          ctx: const PlayContext(
            contextType: ContextType.liked,
            title: 'Liked Songs',
          ),
        ),
      ),
    );
  }
}

class DownloadedSongsPage extends ConsumerWidget {
  const DownloadedSongsPage({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = ref.watch(downloadedTracksProvider);
    return PageFrame(
      child: SereneAsyncView<List<Track>>(
        value: t,
        failedLabel: 'Couldn’t load your downloads · Try again',
        onRetry: () => ref.invalidate(downloadedTracksProvider),
        builder: (tracks) => _SongsPage(
          emptyMessage: 'No downloads yet. Find something to keep.',
          title: 'Downloaded songs',
          meta: '${sereneCount(tracks.length, 'song')} on this $deviceWord',
          cover: CoverArt(
            color: SereneColors.amberFaint,
            size: dp(260),
            icon: SereneIcons.download,
            iconColor: SereneColors.amber,
            iconSize: dp(114),
          ),
          tracks: tracks,
          listKey: 'downloaded',
          ctx: const PlayContext(
            contextType: ContextType.other,
            title: 'Downloaded songs',
          ),
        ),
      ),
    );
  }
}

/// The playlists inside a folder.
class FolderPage extends ConsumerWidget {
  const FolderPage(this.folder, {super.key});
  final Folder folder;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(playlistsProvider);
    final offline = ref.watch(isOfflineProvider);
    final ready =
        ref.watch(offlineReadyPlaylistsProvider).value ?? const <String>{};
    return PageFrame(
      child: CollapsingPage(
        title: folder.name,
        leading: _backButton(context),
        trailing: TopRoundButton(icon: SereneIcons.moreHorizontal, tooltip: 'More', onTap: () => _more(context, ref)),
        builder: (context, scroll, titleKey, barH) => SereneAsyncView<List<Playlist>>(
            value: lists,
            failedLabel: 'Couldn’t load this folder · Try again',
            onRetry: () => ref.invalidate(playlistsProvider),
            builder: (all) {
              final inside = [
                for (final p in all)
                  if (p.folderId == folder.id) p,
              ];
              return ListView(
                controller: scroll,
                scrollCacheExtent: browseCacheExtent(context),
                padding: EdgeInsets.only(top: barH + dp(8), bottom: dp(40)),
                children: [
                  ListHeader(
                    titleKey: titleKey,
                    showBack: false,
                    cover: FolderCover(inside.take(2).toList(), size: dp(260)),
                    title: folder.name,
                    meta: sereneCount(inside.length, 'playlist'),
                    showActions: false,
                  ),
                  if (inside.isEmpty)
                    SereneEmptyState(
                      message: 'This folder is empty. Move playlists here from their page.',
                      actionLabel: 'Back to library',
                      onAction: () => Navigator.of(context).maybePop(),
                    )
                  else
                    for (final p in inside)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: SereneSpace.gutter,
                        ),
                        child: MediaRow(
                          compact: true,
                          title: p.name,
                          subtitle:
                              'Playlist · ${sereneCount(p.trackCount, 'song')}',
                          cover: CoverHero(
                            id: p.id,
                            child: PlaylistCover(
                              id: p.id,
                              coverUrl: p.coverUrl,
                              size: dp(88),
                              grey: offline && !ready.contains(p.id),
                            ),
                          ),
                          trailing: ready.contains(p.id)
                              ? const SereneDownloadMark(
                                  status: SereneDownloadStatus.done,
                                )
                              : null,
                          unavailable: offline && !ready.contains(p.id),
                          onTap: () => openPlaylist(context, p.id),
                        ),
                      ),
                ],
              );
            },
          ),
      ),
    );
  }

  void _more(BuildContext context, WidgetRef ref) => showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: folder.name,
      scrollable: true,
      child: SettingsGroup(
        children: [
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.edit,
            title: 'Rename folder',
            onTap: () {
              Navigator.pop(c);
              _rename(context, ref);
            },
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.close,
            title: 'Delete folder',
            onTap: () {
              Navigator.pop(c);
              _confirmDelete(context, ref);
            },
          ),
        ],
      ),
    ),
  );

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final name = await promptName(
      context,
      title: 'Rename folder',
      initial: folder.name,
      action: 'Rename',
    );
    if (name == null || name.isEmpty || name == folder.name) return;
    try {
      await ref.read(browseDataProvider).renameFolder(folder.id, name);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
      // The page holds the old name: go back to Library, which shows the new one.
      if (context.mounted) Navigator.of(context).maybePop();
    } catch (_) {
      if (context.mounted) {
        showSereneMessage(context, "Couldn't rename ${folder.name}.");
      }
    }
  }

  Future<void> _confirmDelete(BuildContext context, WidgetRef ref) =>
      showSereneSheet<void>(
        context,
        builder: (c) => SereneDialogScaffold(
          title: "Delete '${folder.name}'?",
          subtitle: 'Its playlists move back to your library.',
          centered: false,
          actions: [
            SereneDialogAction('Delete', () async {
              Navigator.pop(c);
              try {
                await ref.read(browseDataProvider).deleteFolder(folder.id);
                ref.invalidate(foldersProvider);
                refreshBrowse(ref);
                if (context.mounted) Navigator.of(context).maybePop();
              } catch (_) {
                if (context.mounted) {
                  showSereneMessage(context, "Couldn't delete ${folder.name}.");
                }
              }
            }),
            SereneDialogAction(
              'Cancel',
              () => Navigator.pop(c),
              kind: SereneDialogActionKind.secondary,
            ),
          ],
        ),
      );
}
