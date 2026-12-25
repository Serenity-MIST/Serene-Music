/// Local music by folder (feature research #25): the folders you scanned as a
/// tree you tap into, a breadcrumb to go back up, a song count on each folder,
/// and a "Flat list" switch that shows every song under the folder at once.
/// Tapping a song plays that list from that song.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/desktop/device_word.dart';
import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../actions.dart';
import '../../async_view.dart';
import '../../row_list.dart';
import '../../rise_once.dart';
import '../../swipe_row.dart';
import '../../widgets.dart';
import 'local_folders_data.dart';

class LocalFoldersPage extends ConsumerStatefulWidget {
  const LocalFoldersPage({super.key});
  @override
  ConsumerState<LocalFoldersPage> createState() => _LocalFoldersPageState();
}

class _LocalFoldersPageState extends ConsumerState<LocalFoldersPage> {
  /// The folder being looked at; null is the top of the tree.
  String? _path;
  bool _flat = false;
  final _rise = RiseOnce();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _go(String? path) => setState(() {
    _path = path;
    _rise.reset();
    if (_scroll.hasClients) _scroll.jumpTo(0);
  });

  /// Back goes up one folder; at the top it leaves the page.
  void _up() {
    final p = _path;
    if (p == null) {
      Navigator.of(context).maybePop();
    } else {
      _go(parentPath(p));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tree = ref.watch(localFoldersTreeProvider);
    return PopScope(
      canPop: _path == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _up();
      },
      child: PageFrame(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(height: dp(30)),
            PageHeader(
              title: 'Folders',
              subtitle: 'Music on this $deviceWord',
              onBack: _up,
            ),
            SizedBox(height: dp(24)),
            Expanded(
              child: SereneAsyncView<List<LocalFolderNode>>(
                value: tree,
                failedLabel: 'Couldn’t load your folders · Try again',
                onRetry: () => ref.invalidate(localFoldersTreeProvider),
                builder: (nodes) => nodes.isEmpty
                    ? const SereneEmptyState(
                        message: 'No music files on this $deviceWord yet. Scan a folder in Settings.',
                      )
                    : _body(nodes),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(List<LocalFolderNode> nodes) {
    final trail = trailTo(nodes, _path);
    // A folder that has gone from the tree (a rescan) falls back to the top.
    if (_path != null && trail.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _go(null);
      });
    }
    final here = trail.isEmpty ? null : trail.last;
    final subfolders = _flat
        ? const <LocalFolderNode>[]
        : childFolders(nodes, _path);
    final top =
        _path == null && !_flat; // the top of the tree holds only folders
    final songs = top
        ? const AsyncData<List<LocalTrack>>([])
        : ref.watch(localTracksProvider(_path));
    final total =
        here?.trackCount ??
        childFolders(nodes, null).fold<int>(0, (n, e) => n + e.trackCount);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Breadcrumb(trail: trail, onTap: _go),
        SizedBox(height: dp(16)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  sereneCount(total, 'song'),
                  style: SereneType.caption.copyWith(color: SereneColors.ink2),
                ),
              ),
              _FlatToggle(
                flat: _flat,
                onChanged: (v) => setState(() {
                  _flat = v;
                  _rise.reset();
                }),
              ),
            ],
          ),
        ),
        SizedBox(height: dp(8)),
        Expanded(
          child: SereneAsyncView<List<LocalTrack>>(
            key: ValueKey('songs-$_path-$_flat'),
            value: songs,
            failedLabel: 'Couldn’t load these songs · Try again',
            onRetry: () => ref.invalidate(localTracksProvider(_path)),
            builder: (all) {
              // In the tree a folder lists its own files; the songs of its
              // subfolders sit inside those. The flat list has every one.
              final tracks = _flat
                  ? all
                  : [
                      for (final t in all)
                        if (t.folderPath == _path) t,
                    ];
              if (subfolders.isEmpty && tracks.isEmpty) {
                return const SereneEmptyState(
                  message: 'No songs in this folder.',
                );
              }
              return _list(subfolders, tracks, here?.name ?? 'Local music');
            },
          ),
        ),
      ],
    );
  }

  Widget _list(
    List<LocalFolderNode> subfolders,
    List<LocalTrack> tracks,
    String title,
  ) {
    final playable = [for (final t in tracks) t.track];
    final ctx = PlayContext(contextType: ContextType.local, title: title);
    var n = 0; // the row number, for the stagger
    final count = subfolders.length + tracks.length;
    final list = RowListView(
      controller: _scroll,
      padding: EdgeInsets.only(bottom: dp(40)),
      head: [
        for (final f in subfolders)
          _rise.item(
            n++,
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: SereneSpace.gutter,
              ),
              child: MediaRow(
                key: ValueKey('folder-${f.path}'),
                title: f.name,
                subtitle: sereneCount(f.trackCount, 'song'),
                cover: CoverArt(
                  color: SereneColors.surface2,
                  icon: SereneIcons.folder,
                ),
                onTap: () => _go(f.path),
              ),
            ),
          ),
      ],
      count: tracks.length,
      prototype: RowListView.songPrototype(compact: false),
      row: (context, i) => _rise.item(
            subfolders.length + i,
            SwipeSongRow(
              track: playable[i],
              child: BrowseTrackRow(
                key: ValueKey('song-${tracks[i].path}'),
                track: playable[i],
                compact: false,
                subtitle: _flat ? _where(tracks[i]) : null,
                onPlay: () => playCollection(
                  context,
                  ref,
                  tracks: playable,
                  ctx: ctx,
                  start: playable[i],
                ),
              ),
            ),
          ),
    );
    if (count <= 20) return list;
    return SereneFastScroll(
      controller: _scroll,
      itemCount: count,
      labelFor: (i) {
        final t = i < subfolders.length
            ? subfolders[i].name
            : playable[i - subfolders.length].title;
        final s = t.trim();
        return s.isEmpty ? '#' : s.substring(0, 1).toUpperCase();
      },
      child: list,
    );
  }

  /// "Mara Ellis · Low Tide" in the flat list: the artist and the folder it sits in.
  String _where(LocalTrack t) {
    final i = t.folderPath.lastIndexOf(RegExp(r'[/\\]'));
    final folder = i < 0 ? t.folderPath : t.folderPath.substring(i + 1);
    return '${t.track.artistDisplay} · $folder';
  }
}

/// "All folders > Music > Albums": tap a part to jump up to it.
class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({required this.trail, required this.onTap});
  final List<LocalFolderNode> trail;
  final ValueChanged<String?> onTap;

  @override
  Widget build(BuildContext context) {
    final labels = ['All folders', for (final n in trail) n.name];
    return ChipRow(
      key: const ValueKey('folders-breadcrumb'),
      labels: labels,
      selected: labels.length - 1,
      onSelected: (i) => onTap(i == 0 ? null : trail[i - 1].path),
    );
  }
}

/// The "Flat list" switch on the right of the count line.
class _FlatToggle extends StatelessWidget {
  const _FlatToggle({required this.flat, required this.onChanged});
  final bool flat;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => SereneChip(
    key: const ValueKey('folders-flat-toggle'),
    label: flat ? 'Flat list · on' : 'Flat list',
    selected: flat,
    amber: true,
    onTap: () => onChanged(!flat),
  );
}
