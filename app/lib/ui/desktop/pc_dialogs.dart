/// The small windows of the PC app: a new playlist, a new name, choosing songs.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/providers.dart';
import '../../design/desktop/pc_kit.dart';

/// Asks for a name. Null when cancelled or left empty.
Future<String?> askName(BuildContext context, {required String title, String label = 'Name', String action = 'Create', String initial = ''}) =>
    showSereneDialog<String>(context, semanticLabel: title, builder: (_) => _Name(title: title, label: label, action: action, initial: initial));

class _Name extends StatefulWidget {
  const _Name({required this.title, required this.label, required this.action, required this.initial});
  final String title, label, action, initial;
  @override
  State<_Name> createState() => _NameState();
}

class _NameState extends State<_Name> {
  late final _text = TextEditingController(text: widget.initial)..selection = TextSelection(baseOffset: 0, extentOffset: widget.initial.length);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _text,
    builder: (context, _) {
      final name = _text.text.trim();
      final go = name.isEmpty ? null : () => Navigator.pop(context, name);
      return SereneDialogScaffold(
        title: widget.title,
        actions: [SereneDialogAction(widget.action, go), SereneDialogAction('Cancel', () => Navigator.pop(context), kind: SereneDialogActionKind.secondary)],
        child: PcLabelled(widget.label, PcField(controller: _text, hint: widget.label, height: 34, autofocus: true, onSubmitted: (_) => go?.call())),
      );
    },
  );
}

/// A box in a dialog, with its name above it.
class PcLabelled extends StatelessWidget {
  const PcLabelled(this.label, this.child, {super.key});
  final String label;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [Text(label, style: PcType.cell), SizedBox(height: px(6)), child],
  );
}

/// Makes a playlist: its name, the folder it goes in, and whether [songs] go in it.
Future<void> newPlaylist(BuildContext context, WidgetRef ref, {Folder? folder, List<Track> songs = const []}) async {
  var folders = const <Folder>[];
  try {
    folders = await ref.read(foldersProvider.future);
  } catch (_) {/* it can still be made outside a folder */}
  if (!context.mounted) return;
  final out = await showSereneDialog<(String, String?, bool)>(context, semanticLabel: 'New playlist', builder: (_) => _NewPlaylist(folders: folders, folder: folder?.id, songs: songs.length));
  if (out == null || !context.mounted) return;
  final (name, into, withSongs) = out;
  try {
    final data = ref.read(browseDataProvider);
    final p = await data.createPlaylist(name);
    if (into != null) await data.movePlaylistToFolder(p.id, into);
    if (withSongs) await data.addToPlaylist(p.id, [for (final t in songs) t.id]);
    refreshBrowse(ref);
    if (context.mounted) openPlaylist(context, p.id);
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't make the playlist.");
  }
}

class _NewPlaylist extends StatefulWidget {
  const _NewPlaylist({required this.folders, required this.folder, required this.songs});
  final List<Folder> folders;
  final String? folder;
  final int songs;
  @override
  State<_NewPlaylist> createState() => _NewPlaylistState();
}

class _NewPlaylistState extends State<_NewPlaylist> {
  final _name = TextEditingController();
  late String? _folder = widget.folder;
  late bool _add = widget.songs > 0;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _name,
    builder: (context, _) {
      final name = _name.text.trim();
      final go = name.isEmpty ? null : () => Navigator.pop(context, (name, _folder, _add));
      return SereneDialogScaffold(
        title: 'New playlist',
        actions: [SereneDialogAction('Create', go), SereneDialogAction('Cancel', () => Navigator.pop(context), kind: SereneDialogActionKind.secondary)],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            PcLabelled('Name', PcField(controller: _name, hint: '', height: 34, autofocus: true, onSubmitted: (_) => go?.call())),
            if (widget.folders.isNotEmpty) ...[
              SizedBox(height: px(16)),
              PcLabelled(
                'Folder',
                PcDropdown<String?>(name: 'Folder', width: null, options: [(null, 'No folder'), for (final f in widget.folders) (f.id, f.name)], value: _folder, onChanged: (v) => setState(() => _folder = v)),
              ),
            ],
            if (widget.songs > 0) ...[
              SizedBox(height: px(16)),
              PcCheck(widget.songs == 1 ? 'Add the selected song' : 'Add the ${widget.songs} selected songs', value: _add, onChanged: (v) => setState(() => _add = v)),
            ],
          ],
        ),
      );
    },
  );
}

/// Chooses songs for a playlist. Empty when cancelled.
Future<List<Track>> pickSongs(BuildContext context, {required String into}) async =>
    await showSereneDialog<List<Track>>(context, semanticLabel: 'Add songs to $into', builder: (_) => _Pick(into)) ?? const [];

class _Pick extends ConsumerStatefulWidget {
  const _Pick(this.into);
  final String into;
  @override
  ConsumerState<_Pick> createState() => _PickState();
}

class _PickState extends ConsumerState<_Pick> {
  final _text = TextEditingController();
  final _picked = <String, Track>{};
  Timer? _wait;
  String _q = '';

  @override
  void dispose() {
    _wait?.cancel();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final found = _q.isEmpty ? null : ref.watch(searchProvider(_q));
    final local = _q.isEmpty ? null : ref.watch(searchLocalProvider(_q)).value;
    final seen = <String>{};
    final songs = _q.isEmpty
        ? ref.watch(likedTracksProvider).value ?? const <Track>[]
        : [for (final t in [...?local?.tracks, ...?found?.value?.tracks]) if (seen.add(t.id)) t];
    final n = _picked.length;
    return SereneDialogScaffold(
      title: 'Add songs to ${widget.into}',
      actions: [
        SereneDialogAction(n == 0 ? 'Add' : 'Add ${songsLabel(n)}', n == 0 ? null : () => Navigator.pop(context, _picked.values.toList())),
        SereneDialogAction('Cancel', () => Navigator.pop(context), kind: SereneDialogActionKind.secondary),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          PcField(
            controller: _text,
            hint: 'Search for songs',
            icon: SereneIcons.search,
            height: 34,
            autofocus: true,
            onChanged: (v) {
              _wait?.cancel();
              _wait = Timer(const Duration(milliseconds: 250), () {
                if (mounted) setState(() => _q = v.trim());
              });
            },
          ),
          SizedBox(height: px(12)),
          Text(_q.isEmpty ? 'Liked Songs' : 'Results', style: PcType.meta),
          SizedBox(height: px(4)),
          SizedBox(
            height: px(280),
            child: songs.isEmpty
                ? Align(
                    alignment: Alignment.topLeft,
                    child: Padding(
                      padding: EdgeInsets.only(top: px(8)),
                      child: Text(_q.isEmpty ? 'Search for a song to add it.' : (found!.value?.done ?? found.hasError) ? 'Nothing found for “$_q”.' : 'Searching', style: PcType.cell.copyWith(color: PcColors.quiet)),
                    ),
                  )
                : PcScroll(builder: (context, scroll) => ListView.builder(controller: scroll, 
                    itemCount: songs.length,
                    itemExtent: px(44),
                    itemBuilder: (context, i) {
                      final t = songs[i];
                      final on = _picked.containsKey(t.id);
                      return PcTap(
                        onTap: () => setState(() => on ? _picked.remove(t.id) : _picked[t.id] = t),
                        selected: on,
                        color: on ? PcColors.selected : SereneColors.transparent,
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: px(8)),
                          child: Row(
                            children: [
                              CoverArt(image: imageForSize(context, t.artworkUrl, px(32) * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: px(32)),
                              SizedBox(width: px(12)),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell),
                                    Text(t.artistDisplay, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                                  ],
                                ),
                              ),
                              if (on) SereneIcon(SereneIcons.check, size: px(16), color: SereneColors.ink),
                            ],
                          ),
                        ),
                      );
                    },
                  )),
          ),
        ],
      ),
    );
  }
}
