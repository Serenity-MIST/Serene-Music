/// Edit playlist (board 03): name, description, folder, song order and removal.
/// A focused task: pushed over the whole app, so no nav and no mini player.
/// Nothing is written until Save; Save sends only what changed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../actions.dart';
import '../helpers.dart';
import '../providers.dart';
import '../widgets.dart';
import 'collection_page.dart' show PageShell;
import 'playlist/cover_picker.dart';

class EditPlaylistPage extends ConsumerStatefulWidget {
  const EditPlaylistPage(this.playlistId, {super.key});
  final String playlistId;

  @override
  ConsumerState<EditPlaylistPage> createState() => _EditPlaylistPageState();
}

class _EditPlaylistPageState extends ConsumerState<EditPlaylistPage> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  List<PlaylistItem> _items = [];
  final _removed = <String>{};

  /// Moves in the order they were made; replayed on Save.
  final _moves = <(String, InsertAt)>[];
  String? _folderId;
  bool _loaded = false;
  bool _saving = false;
  Playlist? _playlist;

  /// The cover chosen here. Saved straight away, so it shows before Save.
  String? _coverUrl;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _init(Playlist p, List<PlaylistItem> items) {
    _loaded = true;
    _playlist = p;
    _name.text = p.name;
    _description.text = p.description ?? '';
    _items = [...items];
    _folderId = p.folderId;
    _coverUrl = p.coverUrl;
  }

  void _reorder(int from, int to) {
    if (from == to) return;
    setState(() {
      final item = _items.removeAt(from);
      _items.insert(to, item);
      _moves.add((
        item.id,
        to == 0
            ? InsertAt(kind: InsertAtKind.before, id: _items[1].id)
            : InsertAt(kind: InsertAtKind.after, id: _items[to - 1].id),
      ));
    });
  }

  void _remove(PlaylistItem item) {
    setState(() {
      _items.removeWhere((i) => i.id == item.id);
      _removed.add(item.id);
    });
  }

  Future<void> _save() async {
    final p = _playlist;
    if (p == null || _saving) return;
    setState(() => _saving = true);
    final data = ref.read(browseDataProvider);
    try {
      final name = _name.text.trim();
      final desc = _description.text.trim();
      final nameChanged = name.isNotEmpty && name != p.name;
      final descChanged = desc != (p.description ?? '');
      if (nameChanged || descChanged) {
        await data.updatePlaylist(
          p.id,
          name: nameChanged ? name : null,
          description: descChanged ? desc : null,
        );
      }
      for (final (id, at) in _moves) {
        if (!_removed.contains(id)) await data.movePlaylistItem(id, at);
      }
      if (_removed.isNotEmpty) await data.removePlaylistItems(_removed.toList());
      if (_folderId != p.folderId) await data.movePlaylistToFolder(p.id, _folderId);
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      showToast(context, "Couldn't save the changes.");
    }
  }

  Future<void> _pickFolder(List<Folder> folders) {
    return showSereneSheet<void>(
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
              onTap: () {
                Navigator.pop(c);
                setState(() => _folderId = null);
              },
            ),
            for (final f in folders)
              NavRow(
                grouped: true,
                chevron: false,
                icon: SereneIcons.folder,
                title: f.name,
                onTap: () {
                  Navigator.pop(c);
                  setState(() => _folderId = f.id);
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final id = widget.playlistId;
    final p = ref.watch(playlistProvider(id));
    final it = ref.watch(playlistItemsProvider(id));
    final fo = ref.watch(foldersProvider);
    if (!_loaded) {
      if (p.hasError || it.hasError) {
        return PageShell(
          child: ErrorState(
            title: "Couldn't load this playlist",
            message: 'Something went wrong talking to the core. Try again in a moment.',
            onRetry: () {
              ref.invalidate(playlistProvider(id));
              ref.invalidate(playlistItemsProvider(id));
            },
          ),
        );
      }
      if (!p.hasValue || !it.hasValue) return const PageShell(child: LoadingSkeleton());
      final pl = p.value;
      if (pl == null) {
        return const PageShell(
          child: EmptyState(title: 'Playlist not found', message: 'It may have been deleted.'),
        );
      }
      _init(pl, it.value!);
    }
    final pl = _playlist!;
    final folders = fo.value ?? const <Folder>[];
    final folderName = _folderId == null
        ? 'None'
        : folders.where((f) => f.id == _folderId).map((f) => f.name).firstOrNull ?? 'None';
    final cover = coverFor(_coverUrl, pl.id);
    void openPicker() => showCoverPicker(
      context,
      playlistId: pl.id,
      current: _coverUrl,
      onChanged: (u) {
        if (mounted) setState(() => _coverUrl = u);
      },
    );

    return PageFrame(
      tint: tintFor(cover),
      child: ListView(
        padding: EdgeInsets.only(top: dp(30), bottom: dp(60)),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: Row(
              children: [
                IconCircleButton(
                  icon: SereneIcons.close,
                  iconColor: SereneColors.ink,
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                SizedBox(width: dp(24)),
                Expanded(
                  child: Text(
                    'Edit playlist',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.title.copyWith(fontSize: dp(56)),
                  ),
                ),
                Opacity(
                  opacity: _saving ? 0.6 : 1,
                  child: PressableSurface(
                    onTap: _saving ? null : _save,
                    color: SereneColors.amber,
                    pressed: SereneColors.amberPressed,
                    height: SereneSpace.pillH,
                    padding: EdgeInsets.symmetric(horizontal: dp(48)),
                    alignment: Alignment.center,
                    child: Text('Save', style: SereneType.button.copyWith(color: SereneColors.ground)),
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: dp(34)),
          Center(
            child: GestureDetector(
              onTap: openPicker,
              child: SizedBox(
                width: dp(260),
                height: dp(260),
                child: Stack(
                  children: [
                    CoverArt(image: imageFor(_coverUrl), gradient: cover, size: dp(260)),
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: SereneColors.ground.withValues(alpha: 0.5),
                        ),
                        child: Center(
                          child: SereneIcon(SereneIcons.camera, size: dp(72), color: SereneColors.ink),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          SizedBox(height: dp(14)),
          Center(
            child: GestureDetector(onTap: openPicker, child: Text('Change cover', style: SereneType.meta)),
          ),
          const _Label('Name'),
          _Field(controller: _name, hint: 'Playlist name', fieldKey: const ValueKey('edit-name')),
          const _Label('Description'),
          _Field(
            controller: _description,
            hint: 'Add a description',
            dim: true,
            fieldKey: const ValueKey('edit-description'),
          ),
          SizedBox(height: dp(24)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: PressableSurface(
              key: const ValueKey('edit-folder'),
              onTap: () => _pickFolder(folders),
              color: SereneColors.surface,
              height: dp(110),
              padding: EdgeInsets.symmetric(horizontal: dp(40)),
              child: Row(
                children: [
                  SereneIcon(SereneIcons.folder, size: dp(44), color: SereneColors.ink),
                  SizedBox(width: dp(22)),
                  Expanded(child: Text('Move to folder', style: SereneType.row)),
                  Text(folderName, style: SereneType.meta),
                  SizedBox(width: dp(22)),
                  SereneIcon(SereneIcons.chevronRight, size: dp(40), color: SereneColors.ink3),
                ],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(34), SereneSpace.gutter, 0),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                Expanded(child: Text('Songs', style: SereneType.section)),
                Text('Drag to reorder', style: SereneType.meta),
              ],
            ),
          ),
          SizedBox(height: dp(8)),
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            padding: EdgeInsets.zero,
            itemCount: _items.length,
            onReorderItem: _reorder,
            proxyDecorator: (child, index, animation) => _lifted(_items[index]),
            itemBuilder: (context, i) {
              final item = _items[i];
              return Padding(
                key: ValueKey(item.id),
                padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                child: _SongRow(
                  item: item,
                  index: i,
                  onRemove: () => _remove(item),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  /// The row while it is dragged: a surface-2 pill sticking out 20 px each side.
  Widget _lifted(PlaylistItem item) => Material(
    type: MaterialType.transparency,
    child: Padding(
      padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter - dp(20), vertical: dp(4)),
      child: Container(
        padding: EdgeInsets.only(left: dp(20), right: dp(40)),
        decoration: BoxDecoration(
          color: SereneColors.surface2,
          borderRadius: SereneRadii.pill,
          boxShadow: SereneShadows.lifted,
        ),
        child: _SongRow(item: item, index: 0, lifted: true, onRemove: () {}),
      ),
    ),
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(SereneSpace.gutter + dp(44), dp(26), SereneSpace.gutter, dp(10)),
    child: Text(text, style: SereneType.meta),
  );
}

/// Capsule text field (`.field`): 110 px, surface, 44 px padding, amber caret.
class _Field extends StatelessWidget {
  const _Field({required this.controller, required this.hint, this.dim = false, this.fieldKey});
  final TextEditingController controller;
  final String hint;
  final bool dim;
  final Key? fieldKey;
  @override
  Widget build(BuildContext context) {
    final style = SereneType.row.copyWith(color: dim ? SereneColors.ink2 : SereneColors.ink);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Container(
        height: dp(110),
        padding: EdgeInsets.symmetric(horizontal: dp(44)),
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
        alignment: Alignment.centerLeft,
        child: TextField(
          key: fieldKey,
          controller: controller,
          style: style,
          cursorColor: SereneColors.amber,
          cursorWidth: dp(3),
          cursorHeight: dp(46),
          cursorRadius: Radius.circular(dp(2)),
          maxLines: 1,
          decoration: InputDecoration(
            isCollapsed: true,
            border: InputBorder.none,
            hintText: hint,
            hintStyle: style.copyWith(color: SereneColors.ink3),
          ),
        ),
      ),
    );
  }
}

/// One song: drag handle, cover, title and artist, round remove button.
class _SongRow extends StatelessWidget {
  const _SongRow({required this.item, required this.index, required this.onRemove, this.lifted = false});
  final PlaylistItem item;
  final int index;
  final VoidCallback onRemove;
  final bool lifted;

  @override
  Widget build(BuildContext context) {
    final t = item.track;
    final handle = SereneIcon(
      SereneIcons.dragHandle2,
      size: dp(40),
      color: lifted ? SereneColors.amber : SereneColors.ink3,
    );
    return SizedBox(
      height: SereneSpace.compactRowH,
      child: Row(
        children: [
          lifted
              ? handle
              : ReorderableDragStartListener(
                  key: ValueKey('drag-${item.id}'),
                  index: index,
                  child: Semantics(label: 'Drag to reorder ${t.title}', child: handle),
                ),
          SizedBox(width: dp(28)),
          CoverArt(
            image: imageFor(t.artworkUrl),
            gradient: coverFor(t.artworkUrl, t.albumId ?? t.id),
            size: dp(88),
          ),
          SizedBox(width: dp(28)),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                Padding(
                  padding: EdgeInsets.only(top: dp(2)),
                  child: Text(
                    lifted ? '${t.artistDisplay} · moving' : t.artistDisplay,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.meta,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: dp(28)),
          IconCircleButton(
            icon: SereneIcons.minusSmall,
            size: dp(80),
            iconSize: dp(36),
            tooltip: 'Remove ${t.title}',
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
