/// The left side: the four places, your playlists, your music folder and Settings.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart';
import '../mobile/browse/helpers.dart' show songsLabel;
import '../mobile/browse/nav.dart';
import '../mobile/browse/data.dart' show LibraryQuery;
import '../mobile/browse/played_order.dart';
import '../mobile/browse/playlist_cover.dart';
import '../mobile/browse/providers.dart';
import '../mobile/shell/device_strip.dart';
import '../mobile/you/library_arriving.dart';
import '../mobile/you/music_folders.dart';
import '../mobile/you/settings_page.dart';
import '../mobile/you/you_providers.dart' show localFoldersProvider;
import 'pages/pc_collection.dart';
import 'pages/pc_home.dart';
import 'pages/pc_library.dart';
import 'pc_icons.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_dialogs.dart' show newPlaylist;
import 'pc_folders.dart';
import 'pc_nav.dart';
import 'pc_song_extras.dart';
import 'pc_songs.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/design/theme/effects.dart';
import 'package:serene_music/design/theme/theme_art.dart';

class PcSidebar extends ConsumerWidget {
  const PcSidebar({super.key, required this.compact, this.wide = false});

  /// Icons only.
  final bool compact;

  /// Room for a wider one.
  final bool wide;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(pcNavProvider);
    final place = nav.here?.place;
    final lists = ref.watch(playlistsProvider);
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final from = ref.watch(playingContextProvider);
    final liked = ref.watch(likedCountProvider).value ?? 0;
    final watched = ref.watch(localFoldersProvider).value ?? const <LocalFolder>[];

    Widget item(SereneIconData icon, String name, PcPlace p, Widget page, {int count = 0}) => PcSideItem(
      compact: compact,
      name: name,
      selected: place == p,
      leading: SereneIcon(icon, size: px(20), color: place == p ? SereneColors.on : PcColors.quiet),
      strong: true,
      trailing: count == 0 ? null : Text('$count', style: PcType.meta.tabular),
      onTap: () => nav.open(page),
    );

    Widget playlist(Playlist p, {double indent = 0}) => PcDropSongs(
      key: ValueKey('side-${p.id}'),
      onDrop: (songs) => _drop(context, ref, p, songs),
      child: PcSideItem(
        compact: compact,
        indent: indent,
        name: p.name,
        selected: place == PcPlace.playlist && nav.here?.id == p.id,
        playing: from?.contextType == ContextType.playlist && from?.contextId == p.id,
        under: 'Playlist · ${songsLabel(p.trackCount)}',
        leading: PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: px(compact ? 40 : 44)),
        onTap: () => openPlaylist(context, p.id),
        onMenu: (at) => showPcMenu(context, at, playlistMenu(context, ref, p)),
      ),
    );

    final all = lists.value ?? const <Playlist>[];
    final order = ref.watch(playedOrderProvider);
    final known = {for (final f in folders) f.id};
    Widget folderRow(Folder f) => _FolderRow(key: ValueKey('side-f-${f.id}'), folder: f, compact: compact, selected: place == PcPlace.library && nav.here?.id == f.id, children: [
      for (final p in order.playlists([for (final p in all) if (p.folderId == f.id) p])) playlist(p, indent: compact ? 0 : px(12)),
    ]);
    // The library's own order, last played first. Until it is read, and for what it
    // leaves out, the order they are kept in.
    final recent = ref.watch(libraryProvider(const LibraryQuery(LibrarySort.recent, LibraryFilter.playlists))).value;
    final view = recent == null ? null : order.view(recent);
    final rank = {for (final (i, e) in [...?view?.pinned, ...?view?.items].indexed) entryKey(e): i};
    final entries = <(String, Widget)>[
      for (final f in folders) (f.id, folderRow(f)),
      for (final p in all)
        if (p.folderId == null || !known.contains(p.folderId)) (p.id, playlist(p)),
    ].indexed.toList()..sort((a, b) {
      final c = (rank[a.$2.$1] ?? rank.length).compareTo(rank[b.$2.$1] ?? rank.length);
      return c != 0 ? c : a.$1.compareTo(b.$1);
    });
    final rows = [for (final (_, (_, row)) in entries) row];

    final songs = watched.fold<int>(0, (n, f) => n + f.fileCount);
    return SizedBox(
      width: compact ? PcSize.rail : wide ? PcSize.sidebarWide : PcSize.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            decoration: BoxDecoration(color: PcColors.content, borderRadius: PcRadius.panel),
            padding: EdgeInsets.fromLTRB(px(compact ? 4 : 8), px(8), px(compact ? 4 : 8), px(6)),
            child: Column(
              children: [
                item(SereneIcons.home, 'Home', PcPlace.home, const PcHome()),
                item(SereneIcons.library, 'Library', PcPlace.library, const PcLibrary()),
                PcDropSongs(
                  onDrop: (songs) async {
                    for (final t in songs) {
                      await toggleLike(ref, t, true);
                    }
                    if (context.mounted) showSereneMessage(context, 'Added to Liked Songs');
                  },
                  child: item(SereneIcons.heart, 'Liked Songs', PcPlace.liked, const PcLiked(), count: liked),
                ),
                item(SereneIcons.download, 'Downloads', PcPlace.downloads, const PcDownloads()),
              ],
            ),
          ),
          SizedBox(height: PcSize.gap),
          Expanded(child: DecoratedBox(
            decoration: BoxDecoration(color: PcColors.content, borderRadius: PcRadius.panel),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: EdgeInsets.only(left: px(compact ? 0 : 20), right: px(compact ? 0 : 12), top: px(10), bottom: px(compact ? 0 : 6)),
            child: compact
                ? null
                : Row(
                    children: [
                      Expanded(child: Semantics(header: true, child: Text('Playlists', style: PcType.part))),
                      PcIcon(SereneIcons.plus, name: 'New playlist', keys: 'Ctrl+N', size: 32, glyph: 18, onTap: () => newPlaylist(context, ref)),
                    ],
                  ),
          ),
          Expanded(
            child: lists.hasError && !lists.hasValue
                ? Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.all(px(12)),
                      child: compact
                          ? PcIcon(SereneIcons.refresh, name: 'Couldn’t load playlists. Try again', onTap: () => ref.invalidate(playlistsProvider))
                          : PcButton('Couldn’t load · Try again', onTap: () => ref.invalidate(playlistsProvider)),
                    ),
                  )
                : lists.hasValue && rows.isEmpty && !compact
                ? Padding(
                    padding: EdgeInsets.fromLTRB(px(20), px(4), px(20), 0),
                    child: Text('None yet. Press + to make one.', style: PcType.meta),
                  )
                : PcScroll(builder: (context, scroll) => ListView.builder(controller: scroll, padding: EdgeInsets.symmetric(horizontal: px(compact ? 4 : 8)), itemCount: rows.length, itemBuilder: (_, i) => rows[i])),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(px(compact ? 4 : 8), px(8), px(compact ? 4 : 8), px(6)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Watches on a narrow window too: it asks where to go on.
                DeviceWatch(builder: (_, row) => compact || row == null ? const SizedBox.shrink() : row),
                if (!compact) LibraryArrivingLine(padding: EdgeInsets.fromLTRB(px(12), px(8), px(12), px(8))),
                if (watched.isNotEmpty && !compact)
                  PcTap(
                    onTap: () => nav.open(const MusicFoldersPage()),
                    tooltip: watched.map((f) => f.path).join('\n'),
                    label: '${songsLabel(songs)} from ${watched.length == 1 ? watched.first.path : '${watched.length} folders'}',
                    child: SizedBox(
                      height: px(32),
                      child: Padding(
                        padding: EdgeInsets.symmetric(horizontal: px(12)),
                        child: Row(
                          children: [
                            SereneIcon(PcIcons.watched, size: px(15), color: PcColors.quiet),
                            SizedBox(width: px(11)),
                            Expanded(child: Text('${songsLabel(songs)} from ${watched.length == 1 ? watched.first.path : '${watched.length} folders'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta)),
                          ],
                        ),
                      ),
                    ),
                  ),
                PcSideItem(
                  compact: compact,
                  name: 'Settings',
                  selected: place == PcPlace.settings,
                  strong: true,
                  leading: SereneIcon(SereneIcons.settings, size: px(20), color: place == PcPlace.settings ? SereneColors.on : PcColors.quiet),
                  onTap: () => pushBrowse<void>(context, const SettingsPage()),
                ),
              ],
            ),
          ),
            ]),
          )),
        ],
      ),
    );
  }

  Future<void> _drop(BuildContext context, WidgetRef ref, Playlist p, List<Track> songs) => addSongsTo(context, ref, p, songs);
}

class PcSideItem extends StatelessWidget {
  const PcSideItem({super.key, required this.compact, required this.name, required this.selected, required this.leading, required this.onTap, this.onMenu, this.playing = false, this.indent = 0, this.trailing, this.under, this.strong = false});

  /// A second line. Rows that have one are tall, with a cover in front.
  final String? under;

  /// One of the app's own places.
  final bool strong;
  final bool compact, selected, playing;
  final String name;
  final Widget leading;
  final VoidCallback onTap;
  final ValueChanged<Offset>? onMenu;
  final double indent;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(left: indent, bottom: px(2)),
    child: PcTap(
      onTap: () {
        ThemeEffects.instance.came(ThemeCue.tab);
        onTap();
      },
      onMenu: onMenu,
      selected: selected,
      label: playing ? '$name, playing' : name,
      tooltip: compact ? name : null,
      color: selected ? PcColors.selected : SereneColors.transparent,
      child: SizedBox(
        height: under == null ? PcSize.row : px(compact ? 48 : 58),
        child: Stack(
          children: [
            if (compact)
              Center(child: leading)
            else
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(under == null ? 12 : 8)),
                  child: Row(
                    children: [
                      SizedBox(width: px(under == null ? 20 : 44), child: Center(child: leading)),
                      SizedBox(width: px(under == null ? 16 : 12)),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: (strong || under != null ? PcType.rowStrong : PcType.row).copyWith(color: playing ? SereneColors.on : strong && !selected ? SereneColors.ink80 : SereneColors.ink)),
                            if (under != null) ...[SizedBox(height: px(1)), Text(under!, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta)],
                          ],
                        ),
                      ),
                      if (selected && themeArt(ThemeArt.selected) != null) ThemeOr(ThemeArt.selected, size: px(20), own: const SizedBox.shrink()) else ?trailing,
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class _FolderRow extends ConsumerStatefulWidget {
  const _FolderRow({super.key, required this.folder, required this.compact, required this.selected, required this.children});
  final Folder folder;
  final bool compact, selected;
  final List<Widget> children;
  @override
  ConsumerState<_FolderRow> createState() => _FolderRowState();
}

class _FolderRowState extends ConsumerState<_FolderRow> {
  bool _open = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PcSideItem(
        compact: widget.compact,
        name: widget.folder.name,
        selected: widget.selected,
        under: widget.children.length == 1 ? 'Folder · 1 playlist' : 'Folder · ${widget.children.length} playlists',
        leading: Container(
          width: px(widget.compact ? 40 : 44),
          height: px(widget.compact ? 40 : 44),
          decoration: BoxDecoration(color: PcColors.panel, shape: BoxShape.circle),
          child: Center(child: SereneIcon(SereneIcons.folder, size: px(18), color: SereneColors.ink80)),
        ),
        onTap: () => widget.compact ? openFolder(context, widget.folder) : setState(() => _open = !_open),
        onMenu: (at) => showPcMenu(context, at, folderMenu(context, ref, widget.folder)),
        trailing: RotatedBox(quarterTurns: _open ? 1 : 0, child: SereneIcon(SereneIcons.chevronRight, size: px(13), color: SereneColors.ink2)),
      ),
      if (_open) ...widget.children,
    ],
  );
}

