/// Everything saved, as a list with details or as covers, with what is chosen
/// open beside it.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../mobile/browse/actions.dart' show playCollection;
import '../../mobile/browse/data.dart';
import '../../mobile/browse/features/home_extras.dart' show snoozedTracksProvider;
import '../../mobile/browse/features/smart_playlist_page.dart' show openNewSmartPlaylist;
import '../../mobile/browse/features/snooze.dart' show openSnoozedSongs;
import '../../mobile/browse/feature_providers.dart' show albumPlaysProvider, localPlaylistIdsProvider;
import '../../mobile/browse/helpers.dart';
import '../../mobile/browse/list_tools.dart' show QuickFilter, foldText, passesQuickFilter;
import '../../mobile/browse/nav.dart';
import '../../mobile/browse/pages/library/library_derived.dart';
import '../../mobile/browse/pages/library/library_item.dart';
import '../../mobile/browse/pages/library/library_parts.dart' show FolderCover;
import '../../mobile/browse/pages/local_folders/local_folders_data.dart' show childFolders, localFoldersTreeProvider, localTracksProvider, trailTo;
import '../../mobile/browse/played_order.dart';
import '../../mobile/browse/providers.dart';
import '../../mobile/extras/import/import_files.dart';
import '../../mobile/extras/import/import_page.dart';
import '../../mobile/you/music_folders.dart';
import '../pc_data.dart';
import '../pc_dialogs.dart';
import '../pc_folders.dart';
import '../pc_icons.dart';
import '../pc_items.dart';
import '../pc_nav.dart';
import '../pc_songs.dart';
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

/// Covers in place of the list. Kept while Serene is open.
class _Covers extends Notifier<bool> {
  @override
  bool build() => true;
  void set(bool v) => state = v;
}

final _coversProvider = NotifierProvider<_Covers, bool>(_Covers.new);

enum _Tab { all, playlists, albums, artists, files }

enum _By {
  recent('Recent'),
  name('Name'),
  artist('Artist'),
  songs('Most songs'),
  played('Last played'),
  newest('Newest album'),
  most('Most played album');

  const _By(this.label);
  final String label;

  bool get albums => this == newest || this == most;

  /// Biggest or newest first.
  bool get down => this == songs || this == played || albums;
}

/// One thing in the library, whatever it is.
class _Thing {
  const _Thing({required this.key, required this.tile, required this.artist, required this.songs, required this.played, required this.entry});
  final String key;
  final PcTileData tile;
  final String artist;
  final int? songs, played;
  final LibraryEntry entry;
}

class _PcLibraryState extends ConsumerState<PcLibrary> {
  _Tab _tab = _Tab.all;
  _By _by = _By.recent;
  bool _down = false;
  String? _chosen;
  final _focus = FocusNode(debugLabel: 'library');
  final _scroll = PcScrollController();
  final _find = TextEditingController();
  QuickFilter? _quick;
  List<_Thing> _shown = const [];

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    _find.dispose();
    super.dispose();
  }

  Future<void> _newFolder() async {
    final name = await askName(context, title: 'New folder');
    if (name == null) return;
    try {
      await ref.read(browseDataProvider).createFolder(name);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't make the folder.");
    }
  }

  void _sort(_By by) => setState(() {
    if (_by != by) {
      _by = by;
      // The newest play is the one looked for.
      _down = by.down;
    } else if (_down == by.down) {
      _down = !_down;
    } else {
      _by = _By.recent;
    }
  });

  KeyEventResult _key(FocusNode _, KeyEvent e) {
    if (e is KeyUpEvent || _shown.isEmpty) return KeyEventResult.ignored;
    final at = _shown.indexWhere((t) => t.key == _chosen);
    int to;
    switch (e.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        to = (at + 1).clamp(0, _shown.length - 1);
      case LogicalKeyboardKey.arrowUp:
        to = (at - 1).clamp(0, _shown.length - 1);
      case LogicalKeyboardKey.home:
        to = 0;
      case LogicalKeyboardKey.end:
        to = _shown.length - 1;
      case LogicalKeyboardKey.enter || LogicalKeyboardKey.numpadEnter when at >= 0:
        _shown[at].tile.onOpen();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
    setState(() => _chosen = _shown[to].key);
    final top = to * px(52);
    final p = _scroll.position;
    if (top < p.pixels) p.jumpTo(top);
    if (top + px(52) > p.pixels + p.viewportDimension) p.jumpTo((top + px(52) - p.viewportDimension).clamp(0, p.maxScrollExtent));
    return KeyEventResult.handled;
  }

  _Thing _thing(LibraryEntry e, PcItems items, Map<String, int> played, [String? note]) {
    final lists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
    final i = LibraryItem(e, offline: ref.watch(isOfflineProvider), ready: ref.watch(offlineReadyPlaylistsProvider).value ?? const {});
    final tile = switch (e.kind) {
      LibraryEntryKind.playlist when e.playlist != null => items.playlist(e.playlist!),
      LibraryEntryKind.album when e.album != null => items.album(e.album!, note),
      LibraryEntryKind.artist when e.artist != null => items.artist(e.artist!, note),
      LibraryEntryKind.folder => () {
        final inside = [for (final p in lists) if (p.folderId == e.folder?.id && p.folderId != null) p];
        return PcTileData(title: i.title, subtitle: e.count == 1 ? '1 playlist' : '${e.count} playlists', cover: (s) => FolderCover(inside.take(2).toList(), size: s), onOpen: () => i.open(context), onMenu: e.folder == null ? null : (at) => showPcMenu(context, at, folderMenu(context, ref, e.folder!)));
      }(),
      _ => items.liked(e.count),
    };
    return _Thing(
      key: i.key,
      tile: tile,
      artist: switch (e.kind) {
        LibraryEntryKind.album => e.album?.artistDisplay ?? '',
        LibraryEntryKind.artist => note ?? 'Artist',
        LibraryEntryKind.folder => 'Folder',
        _ => 'Playlist',
      },
      songs: switch (e.kind) {
        LibraryEntryKind.album => e.album?.trackCount,
        LibraryEntryKind.playlist => e.playlist?.trackCount ?? e.count,
        LibraryEntryKind.liked => e.count,
        _ => null,
      },
      played: played[e.kind == LibraryEntryKind.liked ? 'liked' : i.id],
      entry: e,
    );
  }

  List<_Thing> _arranged(List<_Thing> all) {
    if (_by == _By.recent) return all;
    final plays = _by == _By.most ? ref.watch(albumPlaysProvider).value ?? const <String, int>{} : const <String, int>{};
    int by(_Thing a, _Thing b) => switch (_by) {
      _By.artist => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()),
      _By.songs => (a.songs ?? 0).compareTo(b.songs ?? 0),
      _By.played => (a.played ?? 0).compareTo(b.played ?? 0),
      _By.newest => (a.entry.album?.releaseDate ?? '').compareTo(b.entry.album?.releaseDate ?? ''),
      _By.most => (plays[a.entry.album?.id] ?? 0).compareTo(plays[b.entry.album?.id] ?? 0),
      _ => a.tile.title.toLowerCase().compareTo(b.tile.title.toLowerCase()),
    };
    return [...all]..sort((a, b) => _down ? by(b, a) : by(a, b));
  }

  @override
  Widget build(BuildContext context) {
    final items = PcItems(context, ref);
    final folder = widget.folder;
    final covers = ref.watch(_coversProvider);
    // Loaded for the More menu, which can't wait.
    ref.watch(snoozedTracksProvider);
    final add = Builder(
      builder: (c) => PcButton(
        'New playlist',
        icon: SereneIcons.plus,
        quiet: true,
        onTap: () => newPlaylist(context, ref, folder: folder),
      ),
    );
    if (folder != null) {
      return PcAsync<List<Playlist>>(
        value: ref.watch(playlistsProvider),
        what: 'this folder',
        onRetry: () => ref.invalidate(playlistsProvider),
        builder: (all) {
          final inside = ref.watch(playedOrderProvider).playlists([for (final p in all) if (p.folderId == folder.id) p]);
          return PcPage(slivers: [
            SliverToBoxAdapter(child: PcTitle(folder.name, trailing: [
              add,
              Builder(builder: (c) => PcIcon(SereneIcons.moreHorizontal, name: 'More', color: SereneColors.ink, onTap: () => showPcMenuUnder(c, folderMenu(context, ref, folder, open: false, onGone: () => Navigator.of(context).maybePop())))),
            ])),
            if (inside.isEmpty)
              SliverToBoxAdapter(child: PcEmpty('This folder is empty', 'Right-click a playlist and choose Move to folder.', action: 'New playlist here', onAction: () => newPlaylist(context, ref, folder: folder)))
            else
              PcGrid([for (final p in inside) items.playlist(p)]),
          ]);
        },
      );
    }

    return PcTinted(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: px(24)),
          PcTitle('Library', bottom: 8, trailing: [
            add,
            PcButton('Add folder', icon: SereneIcons.folderPlus, quiet: true, onTap: () => pushBrowse<void>(context, const MusicFoldersPage())),
            Builder(
              builder: (c) => PcIcon(SereneIcons.moreHorizontal, name: 'More', color: SereneColors.ink, onTap: () => showPcMenuUnder(c, [
                PcMenuItem(SereneIcons.sparkles, 'New smart playlist', () => openNewSmartPlaylist(context)),
                PcMenuItem(SereneIcons.folder, 'New playlist folder', _newFolder),
                if (ref.read(snoozedTracksProvider).value?.isNotEmpty ?? false) PcMenuItem(SereneIcons.alarm, 'Snoozed songs', () => openSnoozedSongs(context)),
                null,
                PcMenuItem(SereneIcons.link, 'Import from a link', () => pushBrowse<void>(context, const ImportPlaylistPage())),
                PcMenuItem(SereneIcons.importTray, 'Import from files', () => pushBrowse<void>(context, const ImportFilesPage())),
              ])),
            ),
            if (_tab != _Tab.files) PcIcon(covers ? SereneIcons.viewList : SereneIcons.viewGrid, name: covers ? 'Show as a list' : 'Show covers', color: SereneColors.ink, onTap: () => ref.read(_coversProvider.notifier).set(!covers)),
          ]),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(10)),
            child: PcTabs<_Tab>(
              tabs: const [(_Tab.all, 'Everything'), (_Tab.playlists, 'Playlists'), (_Tab.albums, 'Albums'), (_Tab.artists, 'Artists'), (_Tab.files, 'Files on this PC')],
              selected: _tab,
              line: false,
              onChanged: (t) => setState(() {
                _tab = t;
                _chosen = null;
                if (_by.albums && t != _Tab.albums) _by = _By.recent;
              }),
            ),
          ),
          if (_tab != _Tab.files) _tools(),
          Expanded(child: _tab == _Tab.files ? const _Files() : _entries(items, covers)),
        ],
      ),
    );
  }

  /// Find, which ones, and in what order.
  Widget _tools() => Padding(
    padding: EdgeInsets.fromLTRB(PcSize.gutter, px(12), PcSize.gutter, px(4)),
    child: Wrap(
      spacing: px(8),
      runSpacing: px(8),
      children: [
        PcField(controller: _find, hint: 'Find in your library', icon: PcIcons.filter, width: px(220), onChanged: (_) => setState(() {})),
        PcDropdown<QuickFilter?>(
          name: 'Show',
          options: const [(null, 'All of it'), (QuickFilter.downloaded, 'Downloaded'), (QuickFilter.liked, 'With liked songs'), (QuickFilter.local, 'From your files')],
          value: _quick,
          onChanged: (q) => setState(() => _quick = q),
        ),
        PcDropdown<_By>(
          name: 'Sort by',
          options: [for (final b in _By.values) if (!b.albums || _tab == _Tab.albums) (b, b.label)],
          value: _by,
          onChanged: (b) => setState(() {
            _by = b;
            _down = b.down;
          }),
        ),
      ],
    ),
  );

  /// What the tab and the filter leave, with a note on the ones that are here
  /// only for some of their songs. Albums and artists of your songs count, saved or not.
  List<(LibraryEntry, String?)> _wanted(LibraryView v) {
    final all = [...v.pinned, ...v.items];
    final liked = ref.watch(likedTracksProvider).value ?? const <Track>[];
    final saved = ref.watch(downloadedTracksProvider).value ?? const <Track>[];
    List<(LibraryEntry, String?)> of(List<DerivedEntry> d) => [for (final e in d) (e.entry, e.note)];
    final some = switch (_quick) {
      QuickFilter.liked => liked,
      QuickFilter.downloaded => saved,
      QuickFilter.local => [for (final f in ref.watch(localTracksProvider(null)).value ?? const <LocalTrack>[]) f.track],
      null => null,
    };
    if (some != null) {
      final lists = [
        for (final e in all)
          if (e.kind == LibraryEntryKind.playlist || e.kind == LibraryEntryKind.liked)
            if (passesQuickFilter(
              LibraryItem(e, offline: false, ready: const {}),
              _quick,
              downloadedPlaylists: ref.watch(offlineReadyPlaylistsProvider).value ?? const {},
              localPlaylists: _quick == QuickFilter.local ? ref.watch(localPlaylistIdsProvider).value ?? const {} : const {},
            ))
              (e, null as String?),
      ];
      final albums = _tab == _Tab.all || _tab == _Tab.albums ? of(albumsWithSongs(some, all, verb: _quick == QuickFilter.liked ? 'liked' : _quick == QuickFilter.local ? 'on this PC' : 'downloaded')) : const <(LibraryEntry, String?)>[];
      return switch (_tab) {
        _Tab.albums => albums,
        _Tab.artists => of(artistsOfSongs(some, all)),
        _Tab.playlists => lists,
        _ => [...lists, ...albums],
      };
    }
    if (_tab == _Tab.artists) return of(allLibraryArtists(followed: all, songs: {for (final t in [...liked, ...saved]) t.id: t}.values.toList(), played: ref.watch(playedArtistsProvider).value ?? const []));
    return [for (final e in all) (e, null)];
  }

  Widget _entries(PcItems items, bool covers) {
    final played = ref.watch(lastPlayedProvider).value ?? const <String, int>{};
    final order = ref.watch(playedOrderProvider);
    final filter = switch (_tab) {
      _Tab.playlists => LibraryFilter.playlists,
      _Tab.albums => LibraryFilter.albums,
      _Tab.artists => LibraryFilter.artists,
      _ => LibraryFilter.all,
    };
    return ref.watch(libraryProvider(LibraryQuery(LibrarySort.recent, filter))).when(
      skipLoadingOnReload: true,
      skipLoadingOnRefresh: true,
      loading: () => Padding(padding: EdgeInsets.all(PcSize.gutter), child: const LoadingSkeleton(caption: 'Loading your library', rows: 5)),
      error: (_, _) => PcEmpty('Couldn’t load your library', 'Your music is safe. This is only the list.', action: 'Try again', onAction: () => ref.invalidate(libraryProvider)),
      data: (found) {
        final v = order.view(found);
        final words = foldText(_find.text).split(' ').where((w) => w.isNotEmpty).toList();
        _shown = _arranged([
          for (final (e, note) in _wanted(v))
            if (_thing(e, items, played, note) case final t when words.every(foldText('${t.tile.title} ${t.artist}').contains)) t,
        ]);
        if (_shown.isEmpty && (words.isNotEmpty || _quick != null)) {
          return PcEmpty(
            words.isEmpty ? 'Nothing here fits' : 'Nothing matches “${_find.text.trim()}”',
            _quick == null ? 'Names and artists are searched.' : 'Only part of your library is showing.',
            action: 'Show all of it',
            onAction: () => setState(() {
              _find.clear();
              _quick = null;
            }),
          );
        }
        if (_shown.isEmpty) {
          return switch (_tab) {
            _Tab.playlists => PcEmpty('No playlists yet', 'Make one, or import one from a link or a file.', action: 'New playlist', onAction: () => newPlaylist(context, ref)),
            _ => PcEmpty('Nothing saved yet', 'Songs you like and albums you save are kept here.', action: 'Search for music', onAction: () => ref.read(pcNavProvider).open(const PcSearch())),
          };
        }
        if (covers) {
          return PcScroll(builder: (context, scroll) => CustomScrollView(controller: scroll, slivers: [
            SliverToBoxAdapter(child: SizedBox(height: px(12))),
            PcGrid([for (final t in _shown) t.tile]),
            SliverToBoxAdapter(child: SizedBox(height: px(40))),
          ]));
        }
        return LayoutBuilder(
          builder: (context, box) {
            final beside = box.maxWidth >= px(860);
            final chosen = _shown.where((t) => t.key == _chosen).firstOrNull ?? _shown.first;
            return Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _list(beside ? chosen.key : _chosen)),
                if (beside) _Preview(key: ValueKey(chosen.key), thing: chosen),
              ],
            );
          },
        );
      },
    );
  }

  Widget _list(String? chosen) => Column(
    children: [
      _Names(by: _by, down: _down, onSort: _sort),
      Expanded(
        child: Focus(
          focusNode: _focus,
          onKeyEvent: _key,
          child: Scrollbar(
            controller: _scroll,
            child: ListView.builder(
              controller: _scroll,
              itemCount: _shown.length,
              itemExtent: px(52),
              itemBuilder: (context, i) {
                final t = _shown[i];
                return _Line(
                  thing: t,
                  chosen: t.key == chosen,
                  onChoose: () {
                    _focus.requestFocus();
                    setState(() => _chosen = t.key);
                  },
                );
              },
            ),
          ),
        ),
      ),
    ],
  );
}

/// The columns' widths, the same for the names and the rows.
class _Cells extends StatelessWidget {
  const _Cells(this.cells);

  /// Name, artist, songs, length, played.
  final List<Widget> cells;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Row(
      children: [
        Expanded(flex: 24, child: cells[0]),
        if (box.maxWidth > px(460)) Expanded(flex: 14, child: cells[1]),
        SizedBox(width: px(56), child: cells[2]),
        SizedBox(width: px(84), child: cells[3]),
      ],
    ),
  );
}

class _Names extends StatelessWidget {
  const _Names({required this.by, required this.down, required this.onSort});
  final _By by;
  final bool down;
  final ValueChanged<_By> onSort;
  @override
  Widget build(BuildContext context) {
    Widget name(String text, _By b) => PcTap(
      onTap: () => onSort(b),
      hover: SereneColors.transparent,
      label: by == b ? '$text, sorted' : 'Sort by $text',
      child: SizedBox(
        height: px(32),
        child: Row(
          children: [
            Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta.copyWith(color: by == b ? SereneColors.ink : null))),
            if (by == b) ...[SizedBox(width: px(4)), RotatedBox(quarterTurns: down ? 0 : 2, child: SereneIcon(SereneIcons.arrowDown, size: px(11), color: SereneColors.ink))],
          ],
        ),
      ),
    );
    return Container(
      margin: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
      padding: EdgeInsets.symmetric(horizontal: px(12)),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: PcColors.line, width: px(1)))),
      child: _Cells([name('Name', _By.name), name('Artist', _By.artist), name('Songs', _By.songs), name('Played', _By.played)]),
    );
  }
}

class _Line extends StatefulWidget {
  const _Line({required this.thing, required this.chosen, required this.onChoose});
  final _Thing thing;
  final bool chosen;
  final VoidCallback onChoose;
  @override
  State<_Line> createState() => _LineState();
}

class _LineState extends State<_Line> {
  Duration _last = Duration.zero;

  /// One click chooses it, two open it, as in File Explorer.
  void _down(PointerDownEvent e) {
    if (e.buttons == kSecondaryButton) return widget.onChoose();
    if (e.buttons != kPrimaryButton) return;
    final twice = e.timeStamp - _last < const Duration(milliseconds: 400);
    _last = twice ? Duration.zero : e.timeStamp;
    widget.onChoose();
    if (twice) widget.thing.tile.onOpen();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.thing;
    Widget cell(String s) => Padding(padding: EdgeInsets.only(right: px(12)), child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell.copyWith(color: PcColors.quiet)));
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12), vertical: px(1)),
      child: Listener(
        onPointerDown: _down,
        child: ExcludeFocus(
          child: PcTap(
            onTap: () {},
            onMenu: t.tile.onMenu,
            selected: widget.chosen,
            label: '${t.tile.title}, ${t.artist}',
            color: widget.chosen ? PcColors.selected : SereneColors.transparent,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: px(12)),
              child: _Cells([
                Row(
                  children: [
                    t.tile.cover(px(40)),
                    SizedBox(width: px(12)),
                    Expanded(child: Text(t.tile.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row.copyWith(color: t.tile.playing ? SereneColors.on : null))),
                    SizedBox(width: px(12)),
                  ],
                ),
                cell(t.artist),
                cell(t.songs == null ? '' : '${t.songs}'),
                cell(t.played == null ? '' : dayWords(t.played!)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// What is chosen in the list, with its songs.
class _Preview extends ConsumerWidget {
  const _Preview({super.key, required this.thing});
  final _Thing thing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final e = thing.entry;
    final tile = thing.tile;
    final AsyncValue<List<Track>> tracks = switch (e.kind) {
      LibraryEntryKind.album when e.album != null => ref.watch(albumPageProvider(e.album!.id)).whenData((p) => p?.tracks ?? const []),
      LibraryEntryKind.playlist when e.playlist != null => ref.watch(playlistTracksProvider(e.playlist!.id)),
      LibraryEntryKind.liked => ref.watch(likedTracksProvider),
      LibraryEntryKind.artist when e.artist != null => ref.watch(artistPageProvider(e.artist!.id)).whenData((p) => p?.topTracks ?? const []),
      _ => const AsyncData([]),
    };
    final ctx = switch (e.kind) {
      LibraryEntryKind.album => PlayContext(contextType: ContextType.album, contextId: e.album?.id, title: tile.title),
      LibraryEntryKind.playlist => PlayContext(contextType: ContextType.playlist, contextId: e.playlist?.id, title: tile.title),
      LibraryEntryKind.artist => PlayContext(contextType: ContextType.artist, contextId: e.artist?.id, title: tile.title),
      _ => PlayContext(contextType: ContextType.liked, title: tile.title),
    };
    final songs = tracks.value ?? const <Track>[];
    final now = ref.watch(nowPlayingIdProvider);
    void play({Track? start, bool shuffle = false}) => playCollection(context, ref, tracks: songs, ctx: ctx, start: start, shuffle: shuffle);
    final year = (e.album?.releaseDate?.length ?? 0) >= 4 ? e.album!.releaseDate!.substring(0, 4) : null;
    return Container(
      width: px(348),
      margin: EdgeInsets.fromLTRB(0, px(12), PcSize.gutter - px(12), px(12)),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: PcRadius.panel,
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [PcTones.wash, PcTones.stuck, PcColors.panel], stops: const [0, 0.55, 1]),
      ),
      child: PcScroll(builder: (context, scroll) => ListView(controller: scroll, 
        padding: EdgeInsets.fromLTRB(px(20), px(28), px(20), px(24)),
        children: [
          Center(child: tile.cover(px(220))),
          SizedBox(height: px(18)),
          Text(tile.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: PcType.page.copyWith(fontSize: px(20))),
          SizedBox(height: px(3)),
          Text(e.kind == LibraryEntryKind.album ? [thing.artist, ?year].join(', ') : tile.subtitle, style: PcType.meta),
          SizedBox(height: px(14)),
          Wrap(
            spacing: px(4),
            runSpacing: px(4),
            children: [
              if (e.kind == LibraryEntryKind.folder)
                PcButton('Open', strong: true, onTap: tile.onOpen)
              else ...[
                PcButton('Play', icon: SereneIcons.play, strong: true, onTap: songs.isEmpty ? null : play),
                PcButton('Shuffle', icon: SereneIcons.shuffle, quiet: true, onTap: songs.isEmpty ? null : () => play(shuffle: true)),
                PcButton('Open', quiet: true, onTap: tile.onOpen),
              ],
              if (tile.onMenu != null)
                Builder(
                  builder: (c) => PcIcon(SereneIcons.moreHorizontal, name: 'More', color: SereneColors.ink, onTap: () {
                    final box = c.findRenderObject()! as RenderBox;
                    tile.onMenu!(box.localToGlobal(Offset(0, box.size.height + px(4))));
                  }),
                ),
            ],
          ),
          SizedBox(height: px(12)),
          if (tracks.hasError) Text('Couldn’t load the songs.', style: PcType.meta),
          for (final (i, t) in songs.take(30).indexed)
            PcTap(
              onTap: () => play(start: t),
              onMenu: (at) => showSongMenu(context, ref, at, [t], onPlay: () => play(start: t)),
              label: 'Play ${t.title}',
              child: SizedBox(
                height: px(32),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(8)),
                  child: Row(
                    children: [
                      SizedBox(width: px(24), child: Text('${i + 1}', style: PcType.meta.tabular)),
                      Expanded(child: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell.copyWith(color: t.id == now ? SereneColors.on : null))),
                      SizedBox(width: px(8)),
                      Text(formatDuration(t.durationMs), style: PcType.meta.tabular),
                    ],
                  ),
                ),
              ),
            ),
          if (songs.length > 30) Align(alignment: Alignment.centerLeft, child: PcButton('Show all ${songs.length}', quiet: true, onTap: tile.onOpen)),
        ],
      )),
    );
  }
}

/// The songs in the folders you chose, as one table.
class _Files extends ConsumerStatefulWidget {
  const _Files();
  @override
  ConsumerState<_Files> createState() => _FilesState();
}

/// How the files are listed.
enum _FileView { song, folder, below }

class _FilesState extends ConsumerState<_Files> {
  PcSort _sort = PcSort.none;
  bool _down = false;

  /// Going through the folders, as in File Explorer, in place of every song at once.
  _FileView _by = _FileView.song;
  String? _path;

  bool _here(String? folder) => switch (_by) {
    _FileView.song => true,
    _FileView.folder => folder == _path,
    _FileView.below => _path == null || folder == _path || (folder != null && (folder.startsWith('$_path/') || folder.startsWith('$_path\\'))),
  };

  /// Where you are, and the folders inside.
  Widget _tree() {
    final nodes = ref.watch(localFoldersTreeProvider).value ?? const <LocalFolderNode>[];
    final trail = trailTo(nodes, _path);
    void go(String? p) => setState(() => _path = p);
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (trail.isNotEmpty)
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                PcButton('All folders', quiet: true, onTap: () => go(null)),
                for (final n in trail) ...[
                  SereneIcon(SereneIcons.chevronRight, size: px(13), color: PcColors.quiet),
                  PcButton(n.name, quiet: true, onTap: n == trail.last ? null : () => go(n.path)),
                ],
              ],
            ),
          for (final f in childFolders(nodes, _path))
            PcTap(
              onTap: () => go(f.path),
              child: SizedBox(
                height: px(40),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(12)),
                  child: Row(
                    children: [
                      SereneIcon(SereneIcons.folder, size: px(16), color: SereneColors.ink),
                      SizedBox(width: px(14)),
                      Expanded(child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row)),
                      Text(songsLabel(f.trackCount), style: PcType.meta),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ref.watch(localTracksProvider(null)).when(
    skipLoadingOnReload: true,
    skipLoadingOnRefresh: true,
    loading: () => Padding(padding: EdgeInsets.all(PcSize.gutter), child: const LoadingSkeleton(caption: 'Reading your folders', rows: 5)),
    error: (_, _) => PcEmpty('Couldn’t load your files', 'The files themselves are untouched.', action: 'Try again', onAction: () => ref.invalidate(localTracksProvider)),
    data: (all) {
      if (all.isEmpty) return PcEmpty('No music files yet', 'Choose a folder and Serene plays what is in it.', action: 'Add folder', onAction: () => pushBrowse<void>(context, const MusicFoldersPage()));
      final songs = arrangeSongs([for (final f in all) if (_here(f.folderPath)) f.track], sort: _sort, down: _down);
      return PcScroll(builder: (context, scroll) => CustomScrollView(controller: scroll, 
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(PcSize.gutter, px(12), PcSize.gutter, px(4)),
              child: Row(
                children: [
                  PcDropdown<_FileView>(name: 'Show', options: const [(_FileView.song, 'Every song'), (_FileView.folder, 'By folder'), (_FileView.below, 'Folder and all inside')], value: _by, onChanged: (v) => setState(() => _by = v)),
                  SizedBox(width: px(8)),
                  PcButton('Shuffle', icon: SereneIcons.shuffle, quiet: true, onTap: songs.isEmpty ? null : () => playCollection(context, ref, tracks: songs, ctx: const PlayContext(contextType: ContextType.other, title: 'Files on this PC'), shuffle: true)),
                ],
              ),
            ),
          ),
          if (_by != _FileView.song) SliverToBoxAdapter(child: _tree()),
          if (songs.isNotEmpty) PcSongs(
            tracks: songs,
            sort: _sort,
            sortDown: _down,
            onSort: (s) => setState(() {
              _down = _sort == s && !_down;
              _sort = s;
            }),
            onPlay: (t) => playCollection(context, ref, tracks: songs, ctx: const PlayContext(contextType: ContextType.other, title: 'Files on this PC'), start: t),
          ),
          SliverToBoxAdapter(child: SizedBox(height: px(40))),
        ],
      ));
    },
  );
}
