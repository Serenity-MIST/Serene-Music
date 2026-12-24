/// Everything saved: playlists, albums, artists and folders, as one grid.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../../mobile/browse/actions.dart';
import '../../mobile/browse/data.dart';
import '../../mobile/browse/nav.dart';
import '../../mobile/browse/pages/library/library_item.dart';
import '../../mobile/browse/pages/local_folders/local_folders_page.dart';
import '../../mobile/browse/pages/library/library_parts.dart' show FolderCover;
import '../../mobile/browse/providers.dart';
import '../../mobile/extras/import/import_files.dart';
import '../../mobile/extras/import/import_page.dart';
import '../pc_items.dart';
import '../pc_kit.dart';
import '../pc_nav.dart';
import '../pc_tiles.dart';
import 'pc_collection.dart' show PcAsync;
import 'pc_page.dart';
import 'pc_search.dart';

class PcLibrary extends ConsumerStatefulWidget {
  const PcLibrary({super.key, this.folder});

  /// Only the playlists in this folder.
  final Folder? folder;
  @override
  ConsumerState<PcLibrary> createState() => _PcLibraryState();
}

/// Asks for a name and makes a playlist, in [folder] when given.
Future<void> newPlaylist(BuildContext context, WidgetRef ref, {Folder? folder}) async {
  final name = await promptName(context, title: 'New playlist');
  if (name == null || name.isEmpty) return;
  try {
    final data = ref.read(browseDataProvider);
    final p = await data.createPlaylist(name);
    if (folder != null) await data.movePlaylistToFolder(p.id, folder.id);
    refreshBrowse(ref);
    if (context.mounted) openPlaylist(context, p.id);
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't make the playlist.");
  }
}

class _PcLibraryState extends ConsumerState<PcLibrary> {
  LibraryFilter _filter = LibraryFilter.all;
  LibrarySort _sort = LibrarySort.recent;

  Future<void> _newFolder() async {
    final name = await promptName(context, title: 'New folder');
    if (name == null || name.isEmpty) return;
    try {
      await ref.read(browseDataProvider).createFolder(name);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't make the folder.");
    }
  }

  void _add(BuildContext at) {
    final box = at.findRenderObject()! as RenderBox;
    showPcMenu(context, box.localToGlobal(Offset(0, box.size.height + px(4))), [
      PcMenuItem(SereneIcons.plus, 'New playlist', () => newPlaylist(context, ref, folder: widget.folder)),
      if (widget.folder == null) PcMenuItem(SereneIcons.folderPlus, 'New folder', _newFolder),
      null,
      PcMenuItem(SereneIcons.link, 'Import from a link', () => pushBrowse<void>(context, const ImportPlaylistPage())),
      PcMenuItem(SereneIcons.importTray, 'Import from files', () => pushBrowse<void>(context, const ImportFilesPage())),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final items = PcItems(context, ref);
    final add = Builder(builder: (c) => PcButton('Add', icon: SereneIcons.plus, onTap: () => _add(c)));
    final folder = widget.folder;
    if (folder != null) {
      return PcAsync<List<Playlist>>(
        value: ref.watch(playlistsProvider),
        what: 'this folder',
        onRetry: () => ref.invalidate(playlistsProvider),
        builder: (all) {
          final inside = [for (final p in all) if (p.folderId == folder.id) p];
          return PcPage(slivers: [
            SliverToBoxAdapter(child: PcTitle(folder.name, trailing: [add])),
            if (inside.isEmpty)
              SliverToBoxAdapter(child: PcEmpty('This folder is empty', 'Right-click a playlist and choose Move to folder.', action: 'New playlist here', onAction: () => newPlaylist(context, ref, folder: folder)))
            else
              PcGrid([for (final p in inside) items.playlist(p)]),
          ]);
        },
      );
    }
    final q = LibraryQuery(_sort, _filter);
    final offline = ref.watch(isOfflineProvider);
    final ready = ref.watch(offlineReadyPlaylistsProvider).value ?? const <String>{};
    final lists = ref.watch(playlistsProvider).value ?? const <Playlist>[];

    PcTileData tile(LibraryEntry e) => switch (e.kind) {
      LibraryEntryKind.playlist when e.playlist != null => items.playlist(e.playlist!),
      LibraryEntryKind.album when e.album != null => items.album(e.album!),
      LibraryEntryKind.artist when e.artist != null => items.artist(e.artist!),
      _ => () {
        final i = LibraryItem(e, offline: offline, ready: ready);
        final inside = [for (final p in lists) if (p.folderId == e.folder?.id && p.folderId != null) p];
        return PcTileData(
          title: i.title,
          subtitle: i.subtitle,
          cover: (s) => i.isFolder ? FolderCover(inside.take(2).toList(), size: s) : CoverArt(gradient: i.gradient, icon: SereneIcons.heartFilled, iconSize: s * 0.32, size: s),
          playing: i.isPlayingFrom(ref.watch(playingContextProvider)),
          onOpen: () => i.open(context),
        );
      }(),
    };

    return PcPage(
      slivers: [
        SliverToBoxAdapter(child: PcTitle('Library', trailing: [add])),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, 0, PcSize.gutter, px(12)),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: px(8),
                    runSpacing: px(8),
                    children: [
                      for (final (f, name) in const [
                        (LibraryFilter.all, 'All'),
                        (LibraryFilter.playlists, 'Playlists'),
                        (LibraryFilter.albums, 'Albums'),
                        (LibraryFilter.artists, 'Artists'),
                        (LibraryFilter.downloaded, 'Downloaded'),
                      ])
                        PcChip(name, selected: _filter == f, onTap: () => setState(() => _filter = f)),
                      PcChip('Files', selected: false, onTap: () => pushBrowse<void>(context, const LocalFoldersPage())),
                    ],
                  ),
                ),
                PcTap(
                  onTap: () => setState(() => _sort = _sort == LibrarySort.recent ? LibrarySort.alphabetical : LibrarySort.recent),
                  tooltip: 'Change the order',
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: px(12), vertical: px(7)),
                    child: Row(
                      children: [
                        SereneIcon(SereneIcons.sort, size: px(14), color: SereneColors.ink2),
                        SizedBox(width: px(8)),
                        Text(_sort == LibrarySort.recent ? 'Newest first' : 'A to Z', style: PcType.row.copyWith(fontSize: px(13), color: SereneColors.ink2)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        ref.watch(libraryProvider(q)).when(
          skipLoadingOnReload: true,
          skipLoadingOnRefresh: true,
          loading: () => SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(PcSize.gutter), child: const PageLoadingRows())),
          error: (_, _) => SliverToBoxAdapter(child: PcEmpty('Couldn’t load your library', 'Your music is safe. This is only the list.', action: 'Try again', onAction: () => ref.invalidate(libraryProvider))),
          data: (v) {
            final all = [...v.pinned, ...v.items];
            if (all.isNotEmpty) return PcGrid([for (final e in all) tile(e)]);
            return SliverToBoxAdapter(
              child: switch (_filter) {
                LibraryFilter.playlists => PcEmpty('No playlists yet', 'Make one, or import one from a link or a file.', action: 'New playlist', onAction: () => newPlaylist(context, ref)),
                LibraryFilter.downloaded => const PcEmpty('Nothing downloaded', 'Use the arrow on an album or playlist to keep it on this PC.'),
                _ => PcEmpty('Nothing saved yet', 'Songs you like and albums you save are kept here.', action: 'Search for music', onAction: () => ref.read(pcNavProvider).open(const PcSearch())),
              },
            );
          },
        ),
      ],
    );
  }
}

class PageLoadingRows extends StatelessWidget {
  const PageLoadingRows({super.key});
  @override
  Widget build(BuildContext context) => const LoadingSkeleton(caption: 'Loading your library', rows: 5);
}
