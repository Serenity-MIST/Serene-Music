/// Library (board 01): filter chips, pinned circles, sort + list/grid, the list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/desktop/device_word.dart';
import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../extras/import/import.dart';
import '../../you/library_arriving.dart';
import '../actions.dart';
import '../async_view.dart';
import '../data.dart';
import '../nav.dart';
import '../feature_providers.dart';
import '../features/home_extras.dart';
import '../features/pins.dart';
import '../features/smart_playlist_page.dart' show openNewSmartPlaylist;
import '../features/snooze.dart' show openSnoozedSongs;
import '../list_tools.dart';
import '../providers.dart';
import '../rise_once.dart';
import '../shelf.dart';
import '../widgets.dart';
import 'library/library_item.dart';
import '../row_list.dart';
import 'library/library_derived.dart';
import 'library/library_parts.dart';
import 'local_folders/local_folders_data.dart';
import 'local_folders/local_folders_page.dart';
import 'search_page.dart';

enum _Chip { playlists, albums, artists, folders }

const _chips = [
  ('Playlists', _Chip.playlists),
  ('Albums', _Chip.albums),
  ('Artists', _Chip.artists),
  ('Folders', _Chip.folders),
];

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});
  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  LibrarySortKey _sortKey = LibrarySortKey.recent;
  QuickFilter? _quick;
  _Chip _chip = _Chip.playlists;
  bool _grid = false;

  /// The first screenful of rows arrives with the stagger, once for this page.
  final _rise = RiseOnce();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Playlists and Folders show the whole library (playlists, folders, liked)
  /// and are cut down here; Albums and Artists ask the core for just those.
  LibraryFilter get _filter => switch (_chip) {
    _Chip.albums => LibraryFilter.albums,
    _Chip.artists => LibraryFilter.artists,
    _ => LibraryFilter.all,
  };

  bool _inChip(LibraryItem i) => switch (_chip) {
    _Chip.playlists =>
      i.e.kind == LibraryEntryKind.playlist ||
          i.e.kind == LibraryEntryKind.folder ||
          i.e.kind == LibraryEntryKind.liked,
    _Chip.folders => i.isFolder,
    _ => true,
  };

  Future<void> _create() async {
    final name = await promptName(context, title: 'New playlist');
    if (name == null || name.isEmpty) return;
    try {
      final p = await ref.read(browseDataProvider).createPlaylist(name);
      refreshBrowse(ref);
      if (mounted) {
        showSereneMessage(
          context,
          'Created ${p.name}',
          action: 'View',
          onAction: () => openPlaylist(context, p.id),
        );
      }
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't create the playlist.");
    }
  }

  Future<void> _createFolder() async {
    final name = await promptName(context, title: 'New folder');
    if (name == null || name.isEmpty) return;
    try {
      final f = await ref.read(browseDataProvider).createFolder(name);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
      if (mounted) {
        showSereneMessage(
          context,
          'Created ${f.name}',
          action: 'View',
          onAction: () => openFolder(context, f),
        );
      }
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't create the folder.");
    }
  }

  /// The "+" pop-up: a new playlist, a smart playlist, a new folder, or bring one in from another app.
  Future<void> _plusSheet(bool offline) => showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: 'Add to your library',
      scrollable: true,
      child: SettingsGroup(
        children: [
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.queueAdd,
            title: 'New playlist',
            onTap: () {
              Navigator.pop(c);
              _create();
            },
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.sparkles,
            title: 'New smart playlist',
            subtitle: 'Songs picked by rules, like liked and not played lately',
            onTap: () {
              Navigator.pop(c);
              openNewSmartPlaylist(context);
            },
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.folder,
            title: 'New folder',
            onTap: () {
              Navigator.pop(c);
              _createFolder();
            },
          ),
          if (!offline) NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.download,
            title: 'Import a playlist',
            subtitle: 'From Spotify or YouTube, with a link',
            onTap: () {
              Navigator.pop(c);
              pushBrowse(context, const ImportPlaylistPage());
            },
          ),
          NavRow(
            grouped: true,
            chevron: false,
            icon: SereneIcons.folder,
            title: 'Import from a file',
            subtitle: 'A playlist file or your listening history',
            onTap: () {
              Navigator.pop(c);
              pushBrowse(context, const ImportFilesPage());
            },
          ),
        ],
      ),
    ),
  );

  /// What a Library entry is as a Home pin; folders and Liked Songs cannot be pinned there.
  PinKind? _homePinKind(LibraryItem e) => switch (e.type) {
    EntityType.playlist => PinKind.playlist,
    EntityType.album => PinKind.album,
    EntityType.artist => PinKind.artist,
    _ => null,
  };

  /// Long-press menu: pin to the top of Library, and (playlists, albums, artists) pin to Home.
  Future<void> _pinSheet(LibraryItem e, bool pinned) {
    final homeKind = _homePinKind(e);
    final onHome = homeKind != null && isPinned(ref, homeKind, e.id);
    return showSereneSheet<void>(
      context,
      builder: (c) => SheetScaffold(
        title: e.title,
        child: SettingsGroup(
          children: [
            NavRow(
              grouped: true,
              icon: pinned ? SereneIcons.pin : SereneIcons.pinFilled,
              title: pinned ? 'Unpin' : 'Pin to the top',
              chevron: false,
              onTap: () async {
                Navigator.pop(c);
                final data = ref.read(browseDataProvider);
                try {
                  if (pinned) {
                    await data.unpin(e.type, e.id);
                  } else {
                    await data.pin(e.type, e.id);
                  }
                  ref.invalidate(libraryProvider);
                } catch (_) {
                  if (mounted) {
                    showSereneMessage(
                      context,
                      pinned
                          ? "Couldn't unpin ${e.title}."
                          : "Couldn't pin ${e.title}.",
                    );
                  }
                }
              },
            ),
            if (homeKind != null)
              NavRow(
                grouped: true,
                icon: onHome ? SereneIcons.pinFilled : SereneIcons.pin,
                title: onHome ? 'Unpin from Home' : 'Pin to Home',
                chevron: false,
                onTap: () {
                  Navigator.pop(c);
                  togglePin(context, ref, homeKind, e.id);
                },
              ),
            if (e.e.playlist case final pl?)
              NavRow(
                grouped: true,
                icon: SereneIcons.trash,
                title: 'Delete playlist',
                chevron: false,
                onTap: () {
                  Navigator.pop(c);
                  confirmDeletePlaylist(context, ref, pl);
                },
              ),
          ],
        ),
      ),
    );
  }

  /// The rows for Albums / Artists when they take in your songs; null when the page
  /// should list what Core returned as it always did.
  List<LibraryItem>? _derived(
    LibraryView v,
    List<Track> liked,
    List<Track> downloaded,
    List<Track> local,
    List<RecentItem> played,
    LibraryItem Function(LibraryEntry, {String? note}) item,
  ) {
    List<DerivedEntry>? rows;
    if (_chip == _Chip.albums && _quick != null) {
      rows = switch (_quick!) {
        QuickFilter.downloaded => albumsWithSongs(
          downloaded,
          v.items,
          verb: 'saved',
        ),
        QuickFilter.liked => albumsWithSongs(liked, v.items, verb: 'liked'),
        QuickFilter.local => albumsWithSongs(local, v.items, verb: 'on this phone'),
      };
    } else if (_chip == _Chip.artists) {
      rows = switch (_quick) {
        QuickFilter.downloaded => artistsOfSongs(downloaded, v.items),
        QuickFilter.liked => artistsOfSongs(liked, v.items),
        QuickFilter.local => artistsOfSongs(local, v.items),
        null => allLibraryArtists(
          followed: v.items,
          songs: {
            for (final t in [...liked, ...downloaded]) t.id: t,
          }.values.toList(),
          played: played,
        ),
      };
    }
    return rows == null
        ? null
        : _sortKey == LibrarySortKey.alphabetical
        ? ([for (final r in rows) item(r.entry, note: r.note)]
            ..sort((a, b) => foldText(a.title).compareTo(foldText(b.title))))
        : [for (final r in rows) item(r.entry, note: r.note)];
  }

  @override
  Widget build(BuildContext context) {
    final query = LibraryQuery(_sortKey.core ?? LibrarySort.recent, _filter);
    final view = ref.watch(libraryProvider(query));
    final offline = ref.watch(isOfflineProvider);
    final ready =
        ref.watch(offlineReadyPlaylistsProvider).value ?? const <String>{};
    final dlCount = ref.watch(downloadedTracksProvider).value?.length ?? 0;
    final localCount = _localCount(ref.watch(localFoldersTreeProvider).value);
    final snoozedCount = ref.watch(snoozedTracksProvider).value?.length ?? 0;
    ref.watch(
      homePinsProvider,
    ); // loaded, so the long-press menu knows what is on Home
    final lists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final playCtx = ref.watch(playingContextProvider);
    final sortLabel = _sortKey.label;
    final sortKeys = [
      for (final k in LibrarySortKey.values)
        if (!k.albumsOnly || _chip == _Chip.albums) k,
    ];
    final albumPlays = _sortKey == LibrarySortKey.mostPlayed
        ? (ref.watch(albumPlaysProvider).value ?? const <String, int>{})
        : const <String, int>{};
    final localLists = _quick == QuickFilter.local
        ? (ref.watch(localPlaylistIdsProvider).value ?? const <String>{})
        : const <String>{};

    final wantsSongs = _chip == _Chip.albums || _chip == _Chip.artists;
    final liked = wantsSongs
        ? ref.watch(likedTracksProvider).value ?? const <Track>[]
        : const <Track>[];
    final downloaded = wantsSongs
        ? ref.watch(downloadedTracksProvider).value ?? const <Track>[]
        : const <Track>[];
    final local = wantsSongs && _quick == QuickFilter.local
        ? ref.watch(localSongsProvider).value ?? const <Track>[]
        : const <Track>[];
    // Offline, albums and artists with a song on the phone still open.
    final onPhone = offline
        ? {
            for (final t in ref.watch(downloadedTracksProvider).value ?? const <Track>[]) ...[
              ?t.albumId,
              for (final a in t.artists) a.artistId,
            ],
          }
        : const <String>{};
    final playedArtists = _chip == _Chip.artists && _quick == null
        ? ref.watch(playedArtistsProvider).value ?? const <RecentItem>[]
        : const <RecentItem>[];

    LibraryItem item(LibraryEntry e, {String? note}) => LibraryItem(
      e,
      note: note,
      offline: offline,
      ready: ready,
      onPhone: onPhone,
      folderCovers: e.folder == null
          ? const []
          : [
              for (final p in lists)
                if (p.folderId == e.folder!.id) p,
            ].take(2).toList(),
    );

    return PageFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: dp(30)),
          PageHeader(
            title: 'Library',
            actions: [
              IconCircleButton(
                icon: SereneIcons.search,
                tooltip: 'Search',
                onPressed: () => pushBrowse(context, const SearchPage()),
              ),
              SereneHintTarget(
                id: 'lib.new',
                text: 'New playlists and smart playlists start here.',
                child: IconCircleButton(
                  icon: SereneIcons.plus,
                  filled: true,
                  tooltip: 'Add',
                  onPressed: () => _plusSheet(offline),
                ),
              ),
            ],
          ),
          SizedBox(height: dp(36)),
          LibraryChipLine(
            labels: [for (final f in _chips) f.$1],
            selected: _chips.indexWhere((f) => f.$2 == _chip),
            onSelected: (i) => setState(() {
              _chip = _chips[i].$2;
              if (_chip == _Chip.folders && _quick == QuickFilter.liked) _quick = null;
              if (_chip != _Chip.albums && _sortKey.albumsOnly) {
                _sortKey = LibrarySortKey.recent;
              }
            }),
            quick: _quick,
            onFilter: () async {
              final pick = await showQuickFilterDialog(context, _quick, folders: _chip == _Chip.folders);
              if (pick != null && mounted) setState(() => _quick = pick.filter);
            },
          ),
          LibraryArrivingLine(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(16), SereneSpace.gutter, dp(8)),
          ),
          SizedBox(height: dp(8)),
          Expanded(
            child: SereneAsyncView<LibraryView>(
              key: ValueKey(_filter),
              value: view,
              failedLabel: 'Couldn’t load your library · Try again',
              onRetry: () => ref.invalidate(libraryProvider(query)),
              builder: (v) {
                var n = 0; // the row number, for the stagger
                bool quick(LibraryItem i) => passesQuickFilter(
                  i,
                  _quick,
                  downloadedPlaylists: ready,
                  localPlaylists: localLists,
                ) ||
                    i.isFolder &&
                        _quick != null &&
                        lists.any((p) =>
                            p.folderId == i.id &&
                            switch (_quick!) {
                              QuickFilter.downloaded => ready.contains(p.id),
                              QuickFilter.local => localLists.contains(p.id),
                              QuickFilter.liked => false,
                            });
                // Albums and Artists with a filter, and Artists in general, also count the songs
                // you liked or downloaded (P7), not only what you saved or followed.
                final extras = _derived(
                  v,
                  liked,
                  downloaded,
                  local,
                  playedArtists,
                  item,
                );
                final pinned = [
                  for (final e in v.pinned)
                    if (extras == null && quick(item(e))) item(e),
                ];
                final pinnedKeys = {
                  for (final p in [for (final e in v.pinned) item(e)]) p.key,
                };
                final items = sortAlbums(
                  extras ??
                      [
                        for (final e in v.items)
                          if (!pinnedKeys.contains(item(e).key) &&
                              _inChip(item(e)) &&
                              quick(item(e)))
                            item(e),
                      ],
                  _sortKey,
                  albumPlays,
                );
                final showDl =
                    dlCount > 0 &&
                    _chip == _Chip.playlists &&
                    (_quick == null || _quick == QuickFilter.downloaded);
                final showLocal =
                    localCount > 0 &&
                    _chip == _Chip.playlists &&
                    _quick == null;
                final showSnoozed =
                    snoozedCount > 0 &&
                    _chip == _Chip.playlists &&
                    _quick == null;
                if (pinned.isEmpty &&
                    items.isEmpty &&
                    !showDl &&
                    !showLocal &&
                    !showSnoozed) {
                  return _emptyState(offline);
                }
                // A long list sorted A to Z gets the fast-scroll thumb with the letter.
                final byName =
                    _sortKey == LibrarySortKey.alphabetical &&
                    items.length > 20;
                // Rows already taken by the local, snoozed and downloaded rows, for the stagger.
                final firstRow = [showLocal, showSnoozed, showDl].where((v) => v).length;
                final list = RefreshIndicator(
                  color: SereneColors.amber,
                  backgroundColor: SereneColors.surface,
                  onRefresh: () async => refreshBrowse(ref),
                  child: RowListView(
                    controller: _scroll,
                    padding: EdgeInsets.only(top: dp(28), bottom: dp(40)),
                    count: _grid ? 0 : items.length,
                    prototype: MediaRow(title: 'Playlist', subtitle: 'Playlist', cover: CoverArt(color: SereneColors.surface2)),
                    row: (context, i) {
                      final e = items[i];
                      return _rise.item(
                            firstRow + i,
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: SereneSpace.gutter,
                              ),
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onLongPress: () => _pinSheet(e, false),
                                child: MediaRow(
                                  title: e.title,
                                  titleColor: e.isPlayingFrom(playCtx)
                                      ? SereneColors.amber
                                      : null,
                                  subtitle: e.subtitle,
                                  cover: _rowCover(e),
                                  trailing: e.isPlayingFrom(playCtx)
                                      ? const PlayingMark()
                                      : (e.downloaded
                                            ? const SereneDownloadMark(
                                                status:
                                                    SereneDownloadStatus.done,
                                              )
                                            : null),
                                  unavailable: e.unavailable,
                                  onTap: () => e.open(context),
                                ),
                              ),
                            ),
                          );
                    },
                    head: [
                      if (pinned.isNotEmpty) ...[
                        const SectionHeader(title: 'Pinned'),
                        SizedBox(height: dp(24)),
                        ShelfFade(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            // A fling settles with a circle's start at the gutter.
                            physics: ShelfSnapPhysics(stride: dp(200) + dp(36)),
                            padding: const EdgeInsets.symmetric(
                              horizontal: SereneSpace.gutter,
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (var i = 0; i < pinned.length; i++) ...[
                                  if (i > 0) SizedBox(width: dp(36)),
                                  PinnedCircle(
                                    item: pinned[i],
                                    onTap: () => pinned[i].open(context),
                                    onLongPress: () =>
                                        _pinSheet(pinned[i], true),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        SizedBox(height: dp(48)),
                      ],
                      SortRow(
                        label: sortLabel,
                        onSort: () => setState(() {
                          final i = sortKeys.indexOf(_sortKey);
                          _sortKey = sortKeys[(i + 1) % sortKeys.length];
                        }),
                        grid: _grid,
                        onGrid: (g) => setState(() => _grid = g),
                      ),
                      SizedBox(height: dp(20)),
                      if (_grid)
                        Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: SereneSpace.gutter,
                          ),
                          child: Wrap(
                            spacing: dp(40),
                            runSpacing: dp(24),
                            children: [
                              if (showLocal)
                                _rise.item(
                                  n++,
                                  _LocalFoldersTile(
                                    onTap: () => pushBrowse(
                                      context,
                                      const LocalFoldersPage(),
                                    ),
                                    count: localCount,
                                  ),
                                ),
                              if (showSnoozed)
                                _rise.item(
                                  n++,
                                  _LocalFoldersTile(
                                    key: const ValueKey('library-snoozed'),
                                    title: 'Snoozed songs',
                                    icon: SereneIcons.moon,
                                    onTap: () => openSnoozedSongs(context),
                                    count: snoozedCount,
                                  ),
                                ),
                              if (showDl)
                                _rise.item(
                                  n++,
                                  _DownloadedTile(
                                    onTap: () => openDownloaded(context),
                                    count: dlCount,
                                  ),
                                ),
                              for (final e in items)
                                _rise.item(
                                  n++,
                                  LibraryGridTile(
                                    item: e,
                                    onTap: () => e.open(context),
                                    onLongPress: () => _pinSheet(e, false),
                                  ),
                                ),
                            ],
                          ),
                        )
                      else ...[
                        if (showLocal)
                          _rise.item(
                            n++,
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: SereneSpace.gutter,
                              ),
                              child: MediaRow(
                                key: const ValueKey('library-local-folders'),
                                title: 'Folders on this $deviceWord',
                                subtitle:
                                    '${sereneCount(localCount, 'song')} in your music files',
                                cover: CoverArt(
                                  color: SereneColors.surface2,
                                  icon: SereneIcons.folder,
                                ),
                                onTap: () => pushBrowse(
                                  context,
                                  const LocalFoldersPage(),
                                ),
                              ),
                            ),
                          ),
                        if (showSnoozed)
                          _rise.item(
                            n++,
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: SereneSpace.gutter,
                              ),
                              child: MediaRow(
                                key: const ValueKey('library-snoozed'),
                                title: 'Snoozed songs',
                                subtitle:
                                    '${sereneCount(snoozedCount, 'song')} resting for now',
                                cover: CoverArt(
                                  color: SereneColors.surface2,
                                  icon: SereneIcons.clock,
                                ),
                                onTap: () => openSnoozedSongs(context),
                              ),
                            ),
                          ),
                        if (showDl)
                          _rise.item(
                            n++,
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: SereneSpace.gutter,
                              ),
                              child: MediaRow(
                                title: 'Downloaded songs',
                                subtitle:
                                    '${sereneCount(dlCount, 'song')} saved on their own',
                                cover: CoverArt(
                                  color: SereneColors.amberFaint,
                                  icon: SereneIcons.download,
                                  iconColor: SereneColors.amber,
                                ),
                                onTap: () => openDownloaded(context),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                );
                if (!byName) return list;
                return SereneFastScroll(
                  controller: _scroll,
                  itemCount: items.length,
                  labelFor: (i) {
                    final t = items[i].title.trim();
                    return t.isEmpty ? '#' : t.substring(0, 1).toUpperCase();
                  },
                  child: list,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  /// Songs under the top folders of the local tree (0 when there is no local music).
  int _localCount(List<LocalFolderNode>? nodes) => nodes == null
      ? 0
      : childFolders(nodes, null).fold<int>(0, (n, e) => n + e.trackCount);

  /// Nothing to show: a calm line and the one next step.
  Widget _emptyState(bool offline) {
    final message = switch (_chip) {
      _Chip.playlists when _quick != null => 'Nothing matches this filter yet.',
      _Chip.playlists =>
        'Your library is empty. Make a playlist and it will gather here.',
      _Chip.albums => 'No albums saved yet. Find one to keep.',
      _Chip.artists => 'No artists followed yet. Find one you like.',
      _Chip.folders => 'No folders yet. Make one to group your playlists.',
    };
    final (label, action) = switch (_chip) {
      _ when _quick != null => (
        'Clear filter',
        () => setState(() => _quick = null),
      ),
      _Chip.playlists when !offline => ('New playlist', _create),
      _Chip.folders when !offline => ('New folder', _createFolder),
      _Chip.albums || _Chip.artists => (
        'Search',
        () => pushBrowse(context, const SearchPage()),
      ),
      _ => (null, null),
    };
    return SereneEmptyState(
      message: message,
      actionLabel: label,
      onAction: action,
    );
  }

  Widget _rowCover(LibraryItem e) {
    if (e.isFolder) {
      return CoverArt(color: SereneColors.surface2, icon: SereneIcons.folder);
    }
    if (e.isLiked) {
      return CoverArt(
        gradient: SereneCovers.liked,
        child: SereneIcon(
          SereneIcons.heartCover,
          size: dp(40),
          color: SereneColors.ink,
        ),
      );
    }
    return libraryCover(e, SereneSpace.rowCover);
  }
}

class _DownloadedTile extends StatelessWidget {
  const _DownloadedTile({required this.onTap, required this.count});
  final VoidCallback onTap;
  final int count;
  @override
  Widget build(BuildContext context) => SerenePressable(
    onTap: onTap,
    pressedColor: SereneColors.transparent,
    button: false,
    child: SizedBox(
      width: SereneSpace.circleTileW,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CoverArt(
            color: SereneColors.amberFaint,
            size: dp(170),
            icon: SereneIcons.download,
            iconColor: SereneColors.amber,
            iconSize: dp(75),
          ),
          SizedBox(height: dp(12)),
          Text(
            'Downloaded songs',
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: SereneType.caption.copyWith(
              height: 1.3,
              color: SereneColors.ink,
            ),
          ),
        ],
      ),
    ),
  );
}

/// The grid-view twin of the "Folders on this phone" row.
class _LocalFoldersTile extends StatelessWidget {
  const _LocalFoldersTile({super.key, required this.onTap, required this.count, this.title = 'Folders on this phone', this.icon = SereneIcons.folder});
  final String title;
  final SereneIconData icon;
  final VoidCallback onTap;
  final int count;
  @override
  Widget build(BuildContext context) => SerenePressable(
    onTap: onTap,
    pressedColor: SereneColors.transparent,
    button: false,
    child: SizedBox(
      width: SereneSpace.circleTileW,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CoverArt(
            color: SereneColors.surface2,
            size: dp(170),
            icon: icon,
            iconSize: dp(75),
          ),
          SizedBox(height: dp(12)),
          Text(
            title,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: SereneType.caption.copyWith(
              height: 1.3,
              color: SereneColors.ink,
            ),
          ),
        ],
      ),
    ),
  );
}
