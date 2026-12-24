/// The left side: search, the four places, your playlists, and you.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart';
import '../mobile/browse/add_to_playlist_checks.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/playlist_cover.dart';
import '../mobile/browse/providers.dart';
import '../mobile/you/profile_page.dart';
import '../mobile/you/settings_page.dart';
import '../mobile/you/you_providers.dart' show profileProvider;
import 'pages/pc_collection.dart';
import 'pages/pc_home.dart';
import 'pages/pc_library.dart';
import 'pages/pc_search.dart';
import 'pc_kit.dart';
import 'pc_nav.dart';
import 'pc_songs.dart';

class PcSidebar extends ConsumerWidget {
  const PcSidebar({super.key, required this.compact, required this.searchFocus});

  /// Icons only.
  final bool compact;
  final FocusNode searchFocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(pcNavProvider);
    final place = nav.here?.place;
    final lists = ref.watch(playlistsProvider);
    final folders = ref.watch(foldersProvider).value ?? const <Folder>[];
    final from = ref.watch(playingContextProvider);
    final profile = ref.watch(profileProvider).value;

    Widget item(SereneIconData icon, String name, PcPlace p, Widget page) => PcSideItem(
      compact: compact,
      name: name,
      selected: place == p,
      leading: SereneIcon(icon, size: px(18), color: place == p ? SereneColors.ink : SereneColors.ink2),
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
        leading: PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: px(26)),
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

    return Container(
      width: compact ? PcSize.rail : PcSize.sidebar,
      color: SereneColors.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(px(12), px(12), px(12), px(10)),
            child: compact
                ? Center(child: PcIcon(SereneIcons.search, name: 'Search', keys: 'Ctrl+F', size: 40, onTap: () => nav.open(const PcSearch())))
                : PcSearchBox(focus: searchFocus),
          ),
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
                  child: item(SereneIcons.heart, 'Liked Songs', PcPlace.liked, const PcLiked()),
                ),
                item(SereneIcons.download, 'Downloads', PcPlace.downloads, const PcDownloads()),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(px(20), px(18), px(12), px(4)),
            child: compact
                ? Container(height: px(1), color: SereneColors.line)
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
          Container(height: px(1), color: SereneColors.line),
          Padding(
            padding: EdgeInsets.all(px(8)),
            child: Flex(
              direction: compact ? Axis.vertical : Axis.horizontal,
              children: [
                if (compact)
                  PcIcon(SereneIcons.profile, name: 'Profile', size: 40, onTap: () => pushBrowse<void>(context, const ProfilePage()))
                else
                  Expanded(
                    child: PcSideItem(
                      compact: false,
                      name: (profile?.displayName?.trim().isNotEmpty ?? false) ? profile!.displayName!.trim() : 'Profile',
                      selected: false,
                      leading: SereneIcon(SereneIcons.profile, size: px(18), color: SereneColors.ink2),
                      onTap: () => pushBrowse<void>(context, const ProfilePage()),
                    ),
                  ),
                PcIcon(SereneIcons.settings, name: 'Settings', keys: 'Ctrl+,', size: 40, onTap: () => pushBrowse<void>(context, const SettingsPage())),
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
      color: selected ? SereneColors.fillStrong : SereneColors.transparent,
      child: SizedBox(
        height: px(38),
        child: compact
            ? Center(child: leading)
            : Padding(
                padding: EdgeInsets.symmetric(horizontal: px(12)),
                child: Row(
                  children: [
                    SizedBox(width: px(26), child: Center(child: leading)),
                    SizedBox(width: px(12)),
                    Expanded(
                      child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: (selected ? PcType.rowStrong : PcType.row).copyWith(color: playing ? SereneColors.amber : selected ? SereneColors.ink : SereneColors.chipText)),
                    ),
                    ?trailing,
                  ],
                ),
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
        leading: SereneIcon(SereneIcons.folder, size: px(18), color: SereneColors.ink2),
        onTap: () => widget.compact ? openFolder(context, widget.folder) : setState(() => _open = !_open),
        onMenu: (at) => showPcMenu(context, at, [PcMenuItem(SereneIcons.folder, 'Open folder', () => openFolder(context, widget.folder))]),
        trailing: RotatedBox(quarterTurns: _open ? 1 : 0, child: SereneIcon(SereneIcons.chevronRight, size: px(13), color: SereneColors.ink2)),
      ),
      if (_open) ...widget.children,
    ],
  );
}

/// The search box. Typing opens the results; Esc empties it.
class PcSearchBox extends ConsumerStatefulWidget {
  const PcSearchBox({super.key, required this.focus});
  final FocusNode focus;
  @override
  ConsumerState<PcSearchBox> createState() => _PcSearchBoxState();
}

class _PcSearchBoxState extends ConsumerState<PcSearchBox> {
  late final _text = TextEditingController(text: ref.read(pcQueryProvider));
  Timer? _wait;

  @override
  void initState() {
    super.initState();
    pcSearchFill.addListener(_fill);
  }

  @override
  void dispose() {
    pcSearchFill.removeListener(_fill);
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  void _fill() {
    final q = pcSearchFill.value;
    if (q == null) return;
    pcSearchFill.value = null;
    _text.text = q;
    _go(q);
  }

  void _go(String q) {
    _wait?.cancel();
    ref.read(pcQueryProvider.notifier).set(q);
    if (q.trim().isNotEmpty) ref.read(pcNavProvider).open(const PcSearch());
  }

  @override
  Widget build(BuildContext context) => PcField(
    controller: _text,
    focus: widget.focus,
    hint: 'Search',
    onTap: () => ref.read(pcNavProvider).open(const PcSearch()),
    onSubmitted: _go,
    onChanged: (v) {
      _wait?.cancel();
      if (v.trim().isEmpty) return _go('');
      _wait = Timer(const Duration(milliseconds: 300), () => _go(v));
    },
  );
}
