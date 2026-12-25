/// Edit playlist (board 03): name, description, folder, song order and removal.
/// A focused task: pushed over the whole app, so no nav and no mini player.
/// Nothing is written until Save; Save sends only what changed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../async_view.dart';
import '../fold_away.dart';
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

  /// Rows that are folding away (removed, closing over 200 ms) and are dropped when closed.
  final _folding = <String>{};

  /// The song list, to find which slot a dragged row is over.
  final _listKey = GlobalKey();
  int? _slot;

  /// Moves in the order they were made; replayed on Save.
  final _moves = <(String, InsertAt)>[];
  String? _folderId;
  bool _loaded = false;
  bool _saving = false;
  Playlist? _playlist;

  /// The cover chosen here. Saved straight away, so it shows before Save.
  String? _coverUrl;

  @override
  void initState() {
    super.initState();
    // Typing decides whether Close asks first.
    void typed() {
      if (mounted && _loaded) setState(() {});
    }

    _name.addListener(typed);
    _description.addListener(typed);
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  void _init(Playlist p, List<PlaylistItem> items) {
    _playlist = p;
    _name.text = p.name;
    _description.text = p.description ?? '';
    _items = [...items];
    _folderId = p.folderId;
    _coverUrl = p.coverUrl;
    _loaded = true;
  }

  /// Something here is not saved yet (the cover saves itself).
  bool get _changed {
    final p = _playlist;
    if (p == null) return false;
    final name = _name.text.trim();
    return _removed.isNotEmpty ||
        _moves.isNotEmpty ||
        _folderId != p.folderId ||
        (name.isNotEmpty && name != p.name) ||
        _description.text.trim() != (p.description ?? '');
  }

  Future<void> _askClose() async {
    final nav = Navigator.of(context);
    final drop = await showSereneSheet<bool>(
      context,
      builder: (c) => SereneDialogScaffold(
        title: 'Leave without saving?',
        subtitle: 'Your changes to this playlist are lost.',
        centered: false,
        actions: [
          SereneDialogAction('Keep editing', () => Navigator.pop(c, false)),
          SereneDialogAction('Leave', () => Navigator.pop(c, true), kind: SereneDialogActionKind.secondary),
        ],
      ),
    );
    if (drop == true && mounted) nav.pop();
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
    if (_folding.contains(item.id)) return;
    setState(() {
      _folding.add(item.id);
      _removed.add(item.id);
    });
  }

  /// The row has closed: now it can leave the list.
  void _folded(PlaylistItem item) {
    if (!mounted) return;
    setState(() {
      _items.removeWhere((i) => i.id == item.id);
      _folding.remove(item.id);
    });
  }

  /// A finger is dragging a row: one light tick each time it crosses into another slot.
  void _dragMoved(PointerMoveEvent e) {
    if (_slot == null) return;
    final box = _listKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize || _items.isEmpty) return;
    final y = box.globalToLocal(e.position).dy;
    final slot = (y / (box.size.height / _items.length)).floor().clamp(
      0,
      _items.length - 1,
    );
    if (slot != _slot) {
      _slot = slot;
      SereneHaptics.tick();
    }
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
      if (_removed.isNotEmpty) {
        await data.removePlaylistItems(_removed.toList());
      }
      if (_folderId != p.folderId) {
        await data.movePlaylistToFolder(p.id, _folderId);
      }
      ref.invalidate(foldersProvider);
      refreshBrowse(ref);
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      SereneHaptics.reject();
      showSereneMessage(context, "Couldn't save the changes.");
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
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: EdgeInsets.only(top: dp(28)),
              child: FailedSectionPill(
                label: 'Couldn’t load this playlist · Try again',
                onRetry: () {
                  ref.invalidate(playlistProvider(id));
                  ref.invalidate(playlistItemsProvider(id));
                },
              ),
            ),
          ),
        );
      }
      if (!p.hasValue || !it.hasValue) {
        return PageShell(
          child: SereneLoading<void>.flag(
            loading: true,
            builder: (_) => const SizedBox.shrink(),
          ),
        );
      }
      final pl = p.value;
      if (pl == null) {
        return PageShell(
          child: SereneEmptyState(
            message: 'Playlist not found. It may have been deleted.',
            actionLabel: 'Go back',
            onAction: () => Navigator.of(context).maybePop(),
          ),
        );
      }
      _init(pl, it.value!);
    }
    final pl = _playlist!;
    final folders = fo.value ?? const <Folder>[];
    final folderName = _folderId == null
        ? 'None'
        : folders
                  .where((f) => f.id == _folderId)
                  .map((f) => f.name)
                  .firstOrNull ??
              'None';
    final cover = coverFor(_coverUrl, pl.id);
    void openPicker() => showCoverPicker(
      context,
      playlistId: pl.id,
      current: _coverUrl,
      onChanged: (u) {
        if (mounted) setState(() => _coverUrl = u);
      },
    );

    return PopScope(
      canPop: _saving || !_changed,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _askClose();
      },
      child: PageFrame(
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
                  child: SerenePillButton(
                    label: 'Save',
                    color: SereneColors.amber,
                    onPressed: _saving ? null : _save,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(height: dp(34)),
          Center(
            child: SerenePressable(
              onTap: openPicker,
              shape: const CircleBorder(),
              pressedColor: SereneColors.transparent,
              semanticLabel: 'Change cover',
              child: SizedBox(
                width: dp(260),
                height: dp(260),
                child: Stack(
                  children: [
                    CoverArt(
                      image: imageFor(_coverUrl),
                      gradient: cover,
                      size: dp(260),
                    ),
                    Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: SereneColors.ground.withValues(alpha: 0.5),
                        ),
                        child: Center(
                          child: SereneIcon(
                            SereneIcons.camera,
                            size: dp(72),
                            color: SereneColors.ink,
                          ),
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
            child: SereneTextButton('Change cover', onPressed: openPicker, tone: TextButtonTone.ink, strong: false),
          ),
          const _Label('Name'),
          _Field(
            controller: _name,
            hint: 'Playlist name',
            fieldKey: const ValueKey('edit-name'),
          ),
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
            child: NavRow(
              key: const ValueKey('edit-folder'),
              icon: SereneIcons.folder,
              title: 'Move to folder',
              trailing: Flexible(child: Text(folderName, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
              onTap: () => _pickFolder(folders),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              SereneSpace.gutter,
              dp(34),
              SereneSpace.gutter,
              0,
            ),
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
          Listener(
            onPointerMove: _dragMoved,
            child: ReorderableListView.builder(
              key: _listKey,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              buildDefaultDragHandles: false,
              padding: EdgeInsets.zero,
              itemCount: _items.length,
              onReorderStart: (i) {
                _slot = i;
                SereneHaptics.dragStart();
              },
              onReorderEnd: (_) => _slot = null,
              onReorderItem: _reorder,
              // The lifted row grows to 103% as it leaves the list.
              proxyDecorator: (child, index, animation) => AnimatedBuilder(
                animation: animation,
                builder: (_, _) => Transform.scale(
                  scale:
                      1 + 0.03 * SereneMotion.enter.transform(animation.value),
                  child: _lifted(_items[index]),
                ),
              ),
              itemBuilder: (context, i) {
                final item = _items[i];
                return Padding(
                  key: ValueKey(item.id),
                  padding: const EdgeInsets.symmetric(
                    horizontal: SereneSpace.gutter,
                  ),
                  child: FoldAway(
                    folding: _folding.contains(item.id),
                    onFolded: () => _folded(item),
                    child: _SongRow(
                      item: item,
                      index: i,
                      onRemove: () => _remove(item),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
      ),
    );
  }

  /// The row while it is dragged: a surface-2 pill sticking out 20 px each side.
  Widget _lifted(PlaylistItem item) => Material(
    type: MaterialType.transparency,
    child: Padding(
      padding: EdgeInsets.symmetric(
        horizontal: SereneSpace.gutter - dp(20),
        vertical: dp(4),
      ),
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
    padding: EdgeInsets.fromLTRB(
      SereneSpace.gutter + dp(44),
      dp(26),
      SereneSpace.gutter,
      dp(10),
    ),
    child: Text(text, style: SereneType.meta),
  );
}

/// Capsule text field (`.field`): 110 px, surface, 44 px padding, amber caret.
class _Field extends StatelessWidget {
  const _Field({
    required this.controller,
    required this.hint,
    this.dim = false,
    this.fieldKey,
  });
  final TextEditingController controller;
  final String hint;
  final bool dim;
  final Key? fieldKey;
  @override
  Widget build(BuildContext context) {
    final style = SereneType.row.copyWith(
      color: dim ? SereneColors.ink2 : SereneColors.ink,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Container(
        height: fitText(context, dp(110)),
        padding: EdgeInsets.symmetric(horizontal: dp(44)),
        decoration: const BoxDecoration(
          color: SereneColors.surface,
          borderRadius: SereneRadii.pill,
        ),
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
  const _SongRow({
    required this.item,
    required this.index,
    required this.onRemove,
    this.lifted = false,
  });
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
      height: fitText(context, SereneSpace.compactRowH),
      child: Row(
        children: [
          lifted
              ? handle
              : ReorderableDragStartListener(
                  key: ValueKey('drag-${item.id}'),
                  index: index,
                  child: Semantics(
                    label: 'Drag to reorder ${t.title}',
                    child: handle,
                  ),
                ),
          SizedBox(width: dp(28)),
          CoverArt(
            image: imageFor(t.artworkUrl),
            gradient: coverFor(t.artworkUrl, t.albumId ?? t.id),
            size: SereneSpace.rowCover,
          ),
          SizedBox(width: dp(28)),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: SereneType.row,
                ),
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
