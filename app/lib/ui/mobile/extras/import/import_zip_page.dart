/// Import all playlists at once: the playlists inside a zip, tick the ones to
/// keep. Every song shows at once; Serene finds them in the background, one
/// playlist after the other, also after the app was closed.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show RunningImport, ZippedPlaylist;
import '../../../../design/design.dart';
import '../../browse/actions.dart' show errorText;
import '../../browse/providers.dart' show refreshBrowse;
import '../../browse/selection/selection_tray.dart' show SelectTick;
import '../../browse/widgets.dart';
import '../extras_data.dart';
import 'import_page.dart' show runningImportsProvider;

class ImportZipPage extends ConsumerStatefulWidget {
  const ImportZipPage({super.key, required this.path});
  final String path;
  @override
  ConsumerState<ImportZipPage> createState() => _ImportZipPageState();
}

class _ImportZipPageState extends ConsumerState<ImportZipPage> {
  List<ZippedPlaylist>? _lists;
  final _picked = <String>{};
  String? _error;
  bool _busy = false;
  int? _started;

  @override
  void initState() {
    super.initState();
    _read();
  }

  Future<void> _read() async {
    setState(() => _error = null);
    try {
      final lists = await ref.read(extrasDataProvider).zippedPlaylists(widget.path);
      if (!mounted) return;
      setState(() {
        _lists = lists;
        // Not the playlists that are here already, nor the songs of saved albums:
        // that is no real playlist.
        _picked.addAll([for (final l in lists) if (!l.have && !l.title.startsWith('Saved Albums')) l.file]);
      });
    } catch (e) {
      if (mounted) setState(() => _error = errorText(e, "Couldn't read that zip."));
    }
  }

  Future<void> _import() async {
    if (_busy || _picked.isEmpty) return;
    setState(() => _busy = true);
    try {
      final n = await ref.read(extrasDataProvider).importZippedPlaylists(widget.path, [
        for (final l in _lists!) if (_picked.contains(l.file)) l.file,
      ]);
      if (!mounted) return;
      SereneHaptics.confirm();
      refreshBrowse(ref);
      setState(() => _started = n);
    } catch (e) {
      if (!mounted) return;
      SereneHaptics.reject();
      showSereneMessage(context, errorText(e, "Couldn't start the import."));
      // Some may have been made before it stopped.
      refreshBrowse(ref);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: SereneSpace.screenTop),
        PageHeader(title: 'All playlists at once', onBack: () => Navigator.of(context).maybePop()),
        SizedBox(height: dp(28)),
        Expanded(child: _body()),
      ],
    ),
  );

  Widget _body() {
    if (_error != null) {
      return ErrorState(title: "Couldn't read that zip", message: _error!, retryLabel: 'Try again', onRetry: _read);
    }
    if (_started != null) return _startedBody();
    final lists = _lists;
    if (lists == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
        child: Text('Reading your playlists…', style: SereneType.row),
      );
    }
    final all = _picked.length == lists.length;
    final songs = lists.where((l) => _picked.contains(l.file)).fold(0, (n, l) => n + l.missing);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          child: Row(
            children: [
              Expanded(child: Text('${_picked.length} of ${sereneCount(lists.length, 'playlist')}', style: SereneType.meta)),
              SereneTag(
                all ? 'Untick all' : 'Tick all',
                tone: TagTone.outline,
                onTap: () => setState(() {
                  _picked.clear();
                  if (!all) _picked.addAll(lists.map((l) => l.file));
                }),
              ),
            ],
          ),
        ),
        SizedBox(height: dp(20)),
        Expanded(
          child: ListView.builder(
            itemCount: lists.length,
            itemBuilder: (_, i) => _row(lists[i]),
          ),
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(24), SereneSpace.gutter, dp(40)),
          child: PrimaryButton(
            label: _busy ? 'Starting…' : 'Import ${sereneCount(songs, 'song')}',
            expand: true,
            onPressed: _busy || _picked.isEmpty ? null : _import,
          ),
        ),
      ],
    );
  }

  static String _about(ZippedPlaylist l) => switch (l) {
    ZippedPlaylist(have: false) => sereneCount(l.songs, 'song'),
    ZippedPlaylist(missing: 0) => 'In your library',
    _ => 'In your library, ${sereneCount(l.missing, 'song')} to add',
  };

  Widget _row(ZippedPlaylist l) {
    final on = _picked.contains(l.file);
    return SerenePressable(
      key: ValueKey('zip-${l.file}'),
      scale: false,
      semanticLabel: '${l.title}, ${sereneCount(l.songs, 'song')}',
      toggled: on,
      onTap: () => setState(() => on ? _picked.remove(l.file) : _picked.add(l.file)),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter, vertical: dp(24)),
        child: Row(
          children: [
            SelectTick(picked: on),
            SizedBox(width: dp(32)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
                  Text(_about(l), style: SereneType.meta),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _startedBody() {
    final going = ref.watch(runningImportsProvider).value ?? const <RunningImport>[];
    return ListView(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, dp(40)),
      children: [
        Text('Importing ${sereneCount(_started!, 'playlist')}', style: SereneType.title),
        SizedBox(height: dp(20)),
        Text(
          'They are in your library now, with every song. Tap any song to play it; '
          'Serene looks up the rest in the background. You can leave this page. '
          'If you close Serene, it carries on the next time you open it.',
          style: SereneType.meta,
        ),
        for (final r in going)
          Padding(
            padding: EdgeInsets.only(top: dp(30)),
            child: Text(
              '${r.title}: ${r.queued ? sereneCount(r.total, 'song') : '${r.done} of ${r.total}'}'
              '${r.waiting ? ', waiting for the internet' : ''}',
              style: SereneType.row,
            ),
          ),
      ],
    );
  }
}
