/// The left side: the four places, your playlists, your music folder and Settings.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart';
import '../mobile/browse/add_to_playlist_checks.dart';
import '../mobile/browse/helpers.dart' show songsLabel;
import '../mobile/browse/nav.dart';
import '../mobile/browse/playlist_cover.dart';
import '../mobile/browse/providers.dart';
import '../mobile/you/music_folders.dart';
import '../mobile/you/settings_page.dart';
import '../mobile/you/you_providers.dart' show localFoldersProvider;
import 'pages/pc_collection.dart';
import 'pages/pc_home.dart';
import 'pages/pc_library.dart';
import 'pc_icons.dart';
import '../../design/desktop/pc_kit.dart';
import 'pc_dialogs.dart' show newPlaylist;
import 'pc_nav.dart';
import 'pc_songs.dart';

class PcSidebar extends ConsumerWidget {
  const PcSidebar({super.key, required this.compact});

  /// Icons only.
  final bool compact;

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
      leading: SereneIcon(icon, size: px(16), color: SereneColors.ink),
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
        leading: PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: px(20)),
        onTap: () => openPlaylist(context, p.id),
        onMenu: (at) => showPcMenu(context, at, playlistMenu(context, ref, p)),
      ),
    );

    final all = lists.value ?? const <Playlist>[];
    final known = {for (final f in folders) f.id};
    final rows = <Widget>[
      for (final f in folders)
        _FolderRow(key: ValueKey('side-f-${f.id}'), folder: f, compact: compact, selected: place == PcPlace.library && nav.here?.id == f.id, children: [
          for (final p in all)
            if (p.folderId == f.id) playlist(p, indent: compact ? 0 : px(16)),
        ]),
      for (final p in all)
        if (p.folderId == null || !known.contains(p.folderId)) playlist(p),
    ];

    final songs = watched.fold<int>(0, (n, f) => n + f.fileCount);
    return SizedBox(
      width: compact ? PcSize.rail : PcSize.sidebar,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(height: px(4)),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: px(8)),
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
          Padding(padding: EdgeInsets.fromLTRB(px(12), px(6), px(12), px(8)), child: SizedBox(height: px(1), child: const ColoredBox(color: PcColors.line))),
          Padding(
            padding: EdgeInsets.only(left: px(compact ? 0 : 20), right: px(compact ? 0 : 10), bottom: px(4)),
            child: compact
                ? null
                : Row(
                    children: [
                      Expanded(child: Semantics(header: true, child: Text('Playlists', style: PcType.meta))),
                      PcIcon(SereneIcons.plus, name: 'New playlist', keys: 'Ctrl+N', size: 28, glyph: 15, onTap: () => newPlaylist(context, ref)),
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
                : ListView.builder(padding: EdgeInsets.symmetric(horizontal: px(8)), itemCount: rows.length, itemBuilder: (_, i) => rows[i]),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(px(8), px(8), px(8), px(6)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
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
                  leading: SereneIcon(SereneIcons.settings, size: px(16), color: SereneColors.ink),
                  onTap: () => pushBrowse<void>(context, const SettingsPage()),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _drop(BuildContext context, WidgetRef ref, Playlist p, List<Track> songs) async {
    try {
      final ids = await resolveAddToPlaylist(context, ref, p, [for (final t in songs) t.id]);
      if (ids == null) return;
      await ref.read(browseDataProvider).addToPlaylist(p.id, ids);
      refreshBrowse(ref);
      if (context.mounted) showSereneMessage(context, ids.length == 1 ? 'Added to ${p.name}' : 'Added ${ids.length} songs to ${p.name}');
    } catch (_) {
      if (context.mounted) showSereneMessage(context, "Couldn't add to ${p.name}.");
    }
  }
}

class PcSideItem extends StatelessWidget {
  const PcSideItem({super.key, required this.compact, required this.name, required this.selected, required this.leading, required this.onTap, this.onMenu, this.playing = false, this.indent = 0, this.trailing});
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
      onTap: onTap,
      onMenu: onMenu,
      selected: selected,
      label: playing ? '$name, playing' : name,
      tooltip: compact ? name : null,
      color: selected ? PcColors.selected : SereneColors.transparent,
      child: SizedBox(
        height: PcSize.row,
        child: Stack(
          children: [
            if (selected)
              Positioned(
                left: 0,
                top: px(10),
                width: px(3),
                height: px(16),
                child: DecoratedBox(decoration: BoxDecoration(color: SereneColors.ink, borderRadius: BorderRadius.circular(px(2)))),
              ),
            if (compact)
              Center(child: leading)
            else
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: px(12)),
                  child: Row(
                    children: [
                      SizedBox(width: px(20), child: Center(child: leading)),
                      SizedBox(width: px(12)),
                      Expanded(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row.copyWith(color: playing ? SereneColors.amber : SereneColors.ink))),
                      ?trailing,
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

class _FolderRow extends StatefulWidget {
  const _FolderRow({super.key, required this.folder, required this.compact, required this.selected, required this.children});
  final Folder folder;
  final bool compact, selected;
  final List<Widget> children;
  @override
  State<_FolderRow> createState() => _FolderRowState();
}

class _FolderRowState extends State<_FolderRow> {
  bool _open = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      PcSideItem(
        compact: widget.compact,
        name: widget.folder.name,
        selected: widget.selected,
        leading: SereneIcon(SereneIcons.folder, size: px(16), color: SereneColors.ink),
        onTap: () => widget.compact ? openFolder(context, widget.folder) : setState(() => _open = !_open),
        onMenu: (at) => showPcMenu(context, at, [PcMenuItem(SereneIcons.folder, 'Open folder', () => openFolder(context, widget.folder))]),
        trailing: RotatedBox(quarterTurns: _open ? 1 : 0, child: SereneIcon(SereneIcons.chevronRight, size: px(13), color: SereneColors.ink2)),
      ),
      if (_open) ...widget.children,
    ],
  );
}

