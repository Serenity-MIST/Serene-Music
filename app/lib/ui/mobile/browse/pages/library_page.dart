/// Library (board 01): filter chips, pinned circles, sort + list/grid, the list.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../extras/import/import.dart';
import '../actions.dart';
import '../data.dart';
import '../helpers.dart';
import '../nav.dart';
import '../providers.dart';
import '../widgets.dart';
import 'library/library_item.dart';
import 'library/library_parts.dart';
import 'search_page.dart';

enum _Chip { playlists, albums, artists, folders }

const _chips = [
  ('Playlists', _Chip.playlists),
  ('Albums', _Chip.albums),
  ('Artists', _Chip.artists),
  ('Folders', _Chip.folders),
];

const _sorts = [
  ('Recent', LibrarySort.recent),
  ('A–Z', LibrarySort.alphabetical),
  ('Creator', LibrarySort.creator),
];

class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key});
  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  LibrarySort _sort = LibrarySort.recent;
  _Chip _chip = _Chip.playlists;
  bool _grid = false;

  /// Playlists and Folders show the whole library (playlists, folders, liked)
  /// and are cut down here; Albums and Artists ask the core for just those.
  LibraryFilter get _filter => switch (_chip) {
    _Chip.albums => LibraryFilter.albums,
    _Chip.artists => LibraryFilter.artists,
    _ => LibraryFilter.all,
  };

  bool _inChip(LibraryItem i) => switch (_chip) {
    _Chip.playlists => i.e.kind == LibraryEntryKind.playlist ||
        i.e.kind == LibraryEntryKind.folder ||
        i.e.kind == LibraryEntryKind.liked,
    _Chip.folders => i.isFolder,
    _ => true,
  };

  Future<void> _create() async {
    final name = await promptName(context, title: 'New playlist');
    if (name == null || name.isEmpty) return;
    try {
      await ref.read(browseDataProvider).createPlaylist(name);
      refreshBrowse(ref);
    } catch (_) {
      if (mounted) showToast(context, "Couldn't create the playlist.");
    }
  }

  Future<void> _createFolder() async {
    final name = await promptName(context, title: 'New folder');
    if (name == null || name.isEmpty) return;
    try {
      await ref.read(browseDataProvider).createFolder(name);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
    } catch (_) {
      if (mounted) showToast(context, "Couldn't create the folder.");
    }
  }

  /// The "+" sheet: a new playlist, a new folder, or bring one in from another app.
  Future<void> _plusSheet() => showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: 'Add to your library',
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
            icon: SereneIcons.folder,
            title: 'New folder',
            onTap: () {
              Navigator.pop(c);
              _createFolder();
            },
          ),
          NavRow(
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
        ],
      ),
    ),
  );

  Future<void> _pinSheet(LibraryItem e, bool pinned) => showSereneSheet<void>(
    context,
    builder: (c) => SheetScaffold(
      title: e.title,
      child: NavRow(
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
            if (mounted) showToast(context, 'That did not work.');
          }
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final query = LibraryQuery(_sort, _filter);
    final view = ref.watch(libraryProvider(query));
    final offline = ref.watch(isOfflineProvider);
    final ready = ref.watch(offlineReadyPlaylistsProvider).value ?? const <String>{};
    final dlCount = ref.watch(downloadedTracksProvider).value?.length ?? 0;
    final lists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final sortLabel = _sorts.firstWhere((s) => s.$2 == _sort).$1;

    LibraryItem item(LibraryEntry e) => LibraryItem(
      e,
      offline: offline,
      ready: ready,
      folderCovers: e.folder == null
          ? const []
          : [for (final p in lists) if (p.folderId == e.folder!.id) p].take(2).toList(),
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
              IconCircleButton(
                icon: SereneIcons.plus,
                filled: true,
                tooltip: 'Add',
                onPressed: offline ? null : _plusSheet,
              ),
            ],
          ),
          SizedBox(height: dp(36)),
          ChipRow(
            labels: [for (final f in _chips) f.$1],
            selected: _chips.indexWhere((f) => f.$2 == _chip),
            onSelected: (i) => setState(() => _chip = _chips[i].$2),
          ),
          Expanded(
            child: AsyncView<LibraryView>(
              value: view,
              errorTitle: "Couldn't load your library",
              onRetry: () => ref.invalidate(libraryProvider(query)),
              builder: (v) {
                final pinned = [for (final e in v.pinned) item(e)];
                final pinnedKeys = {for (final p in pinned) p.key};
                final items = [
                  for (final e in v.items)
                    if (!pinnedKeys.contains(item(e).key) && _inChip(item(e))) item(e),
                ];
                final showDl = dlCount > 0 && _chip == _Chip.playlists;
                if (pinned.isEmpty && items.isEmpty && !showDl) {
                  return EmptyState(
                    title: _chip == _Chip.playlists ? 'Your library is empty' : 'Nothing here',
                    message: _chip == _Chip.playlists
                        ? 'Save albums, follow artists and make playlists. They will gather here.'
                        : 'Nothing matches this filter yet.',
                    primaryLabel: _chip == _Chip.playlists && !offline ? 'New playlist' : null,
                    primaryIcon: SereneIcons.plus,
                    onPrimary: _create,
                  );
                }
                return RefreshIndicator(
                  color: SereneColors.amber,
                  backgroundColor: SereneColors.surface,
                  onRefresh: () async => refreshBrowse(ref),
                  child: ListView(
                    padding: EdgeInsets.only(top: dp(44), bottom: dp(40)),
                    children: [
                      if (pinned.isNotEmpty) ...[
                        const SectionHeader(title: 'Pinned'),
                        SizedBox(height: dp(24)),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              for (var i = 0; i < pinned.length; i++) ...[
                                if (i > 0) SizedBox(width: dp(36)),
                                PinnedCircle(
                                  item: pinned[i],
                                  onTap: () => pinned[i].open(context),
                                  onLongPress: () => _pinSheet(pinned[i], true),
                                ),
                              ],
                            ],
                          ),
                        ),
                        SizedBox(height: dp(48)),
                      ],
                      SortRow(
                        label: sortLabel,
                        onSort: () => setState(() {
                          final i = _sorts.indexWhere((s) => s.$2 == _sort);
                          _sort = _sorts[(i + 1) % _sorts.length].$2;
                        }),
                        grid: _grid,
                        onGrid: (g) => setState(() => _grid = g),
                      ),
                      SizedBox(height: dp(20)),
                      if (_grid)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                          child: Wrap(
                            spacing: dp(40),
                            runSpacing: dp(24),
                            children: [
                              if (showDl)
                                _DownloadedTile(onTap: () => openDownloaded(context), count: dlCount),
                              for (final e in items)
                                LibraryGridTile(
                                  item: e,
                                  onTap: () => e.open(context),
                                  onLongPress: () => _pinSheet(e, false),
                                ),
                            ],
                          ),
                        )
                      else ...[
                        if (showDl)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                            child: MediaRow(
                              title: 'Downloaded songs',
                              subtitle: '${songsLabel(dlCount)} saved on their own',
                              cover: CoverArt(
                                color: SereneColors.amberFaint,
                                icon: SereneIcons.download,
                                iconColor: SereneColors.amber,
                              ),
                              onTap: () => openDownloaded(context),
                            ),
                          ),
                        for (final e in items)
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                            child: GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onLongPress: () => _pinSheet(e, false),
                              child: MediaRow(
                                title: e.title,
                                subtitle: e.subtitle,
                                cover: _rowCover(e),
                                trailing: e.downloaded ? const DownloadedMark() : null,
                                unavailable: e.unavailable,
                                onTap: () => e.open(context),
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _rowCover(LibraryItem e) {
    if (e.isFolder) {
      return CoverArt(color: SereneColors.surface2, icon: SereneIcons.folder);
    }
    if (e.isLiked) {
      return CoverArt(
        gradient: SereneCovers.liked,
        child: SereneIcon(SereneIcons.heartCover, size: dp(40), color: SereneColors.ink),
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
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: SizedBox(
      width: SereneSpace.circleTileW,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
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
          style: SereneType.caption.copyWith(height: 1.3, color: SereneColors.ink),
        ),
      ]),
    ),
  );
}
