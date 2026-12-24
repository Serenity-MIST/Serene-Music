/// Import from a file on the phone (plan #68, #69): a playlist file (.m3u or .m3u8) becomes
/// a playlist of the songs the core can match, and a listening-history export (Spotify's
/// `StreamingHistory*.json` or the zip they come in, Google Takeout's
/// `watch-history.json`) adds past plays. Pick
/// the file, wait with a calm progress line, read a short result.
library;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' as b;
import '../../../../design/design.dart';
import '../../browse/actions.dart' show errorText;
import '../../browse/nav.dart';
import '../../browse/widgets.dart';
import 'history_import_progress_page.dart';
import 'history_import_text.dart';
import 'import_page.dart' show ImportPlaylistPage, isPlaylistTable;
import 'import_zip_page.dart';

enum ImportFileKind { playlistFile, playlistZip, historyFile, historyFolder }

/// Asks the phone for a playlist file's path; null when cancelled. Tests swap it.
final importFilePickerProvider = Provider<Future<String?> Function(ImportFileKind kind)>((ref) => (kind) async {
  final r = await FilePicker.pickFiles(dialogTitle: 'Choose a playlist file');
  return r.isEmpty ? null : r.first.path;
});

/// Asks the phone for one or more history files; empty when cancelled. Tests swap it.
/// "History folder" opens the same picker: Android does not let the app read a
/// folder of .json files by its path, so you select all the files in it instead.
final importHistoryPickerProvider = Provider<Future<List<String>> Function(ImportFileKind kind)>((ref) => (kind) async {
  final r = await FilePicker.pickFiles(
    dialogTitle: kind == ImportFileKind.historyFolder
        ? 'Open the folder and select all its history files'
        : 'Choose one or more history files',
    type: FileType.custom,
    allowedExtensions: const ['json', 'zip'],
  );
  return [for (final f in r) ?f.path];
});

final importM3uFnProvider = Provider<Future<b.Playlist> Function(String path)>((ref) => (p) => b.importM3U(path: p));
final importHistoryFnProvider = Provider<Future<b.HistoryImportStart> Function(List<String> paths)>(
  (ref) => (p) => b.startHistoryImport(paths: p),
);
final importHistoryProgressFnProvider = Provider<Future<b.HistoryImportProgress> Function()>(
  (ref) => b.historyImportProgress,
);

/// What a picked zip holds. Tests swap it.
final zipHoldsFnProvider = Provider<Future<b.ZipHolds> Function(String path)>((ref) => (p) => b.zipHolds(path: p));

/// How the background part of a history import is going, asked every second while shown.
final importHistoryProgressProvider = StreamProvider.autoDispose<b.HistoryImportProgress>(
  (ref) => pollHistoryImport(ref.read(importHistoryProgressFnProvider)),
);

sealed class _State {
  const _State();
}

class _Idle extends _State {
  const _Idle();
}

class _Running extends _State {
  const _Running(this.what);
  final String what;
}

class _Done extends _State {
  const _Done(this.text, {this.playlist, this.history = false});
  final String text;
  final b.Playlist? playlist;

  /// A history import: the background progress shows under the result.
  final bool history;
}

class ImportFilesPage extends ConsumerStatefulWidget {
  const ImportFilesPage({super.key});
  @override
  ConsumerState<ImportFilesPage> createState() => _ImportFilesPageState();
}

class _ImportFilesPageState extends ConsumerState<ImportFilesPage> {
  _State _state = const _Idle();

  Future<void> _run(ImportFileKind kind) async {
    if (kind == ImportFileKind.playlistFile || kind == ImportFileKind.playlistZip) return _runPlaylist(kind);
    final List<String> paths;
    try {
      paths = await ref.read(importHistoryPickerProvider)(kind);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't open the file picker.");
      return;
    }
    if (paths.isEmpty || !mounted) return;
    // The playlists zip picked on this row: show its playlists.
    if (paths.length == 1 && _isZip(paths.single)) {
      final holds = await _holds(paths.single);
      if (!mounted) return;
      if (holds != null && holds.playlists && !holds.history) return _openZip(paths.single);
    }
    await _runHistory(paths);
  }

  static bool _isZip(String path) => path.toLowerCase().endsWith('.zip');

  /// Null when it can't be opened: the import itself says what is wrong.
  Future<b.ZipHolds?> _holds(String zip) async {
    try {
      return await ref.read(zipHoldsFnProvider)(zip);
    } catch (_) {
      return null;
    }
  }

  Future<void> _openZip(String zip) =>
      pushOnDesktop<void>(ImportZipPage(path: zip)) ??
      Navigator.of(context).push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'ImportZipPage'), builder: (_) => ImportZipPage(path: zip)));

  Future<void> _runHistory(List<String> paths) async {
    setState(() => _state = _Running(paths.length == 1 ? 'Reading your listening history…' : 'Reading ${paths.length} files…'));
    try {
      final r = await ref.read(importHistoryFnProvider)(paths);
      if (!mounted) return;
      SereneHaptics.confirm();
      setState(() => _state = _Done(historyStartText(r), history: true));
    } catch (e) {
      if (!mounted) return;
      SereneHaptics.reject();
      setState(() => _state = const _Idle());
      showSereneMessage(context, errorText(e, "Couldn't read that history file."));
    }
  }

  Future<void> _runPlaylist(ImportFileKind kind) async {
    final String? path;
    try {
      path = await ref.read(importFilePickerProvider)(kind);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't open the file picker.");
      return;
    }
    if (path == null || !mounted) return;
    // A zip picked on either row opens the list of its playlists.
    if (_isZip(path)) {
      final holds = await _holds(path);
      if (!mounted) return;
      // Spotify sends the listening history as a zip too.
      if (holds != null && holds.history && !holds.playlists) return _runHistory([path]);
      return _openZip(path);
    }
    if (kind == ImportFileKind.playlistZip) {
      showSereneMessage(context, 'Choose the .zip with your playlists.');
      return;
    }
    if (isPlaylistTable(path)) {
      final file = path;
      await (pushOnDesktop<void>(ImportPlaylistPage(file: file)) ??
          Navigator.of(context).push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'ImportPlaylistPage'), builder: (_) => ImportPlaylistPage(file: file))));
      return;
    }
    setState(() => _state = const _Running('Making your playlist…'));
    try {
      final p = await ref.read(importM3uFnProvider)(path);
      if (!mounted) return;
      SereneHaptics.confirm();
      setState(() => _state = _Done('Made ${p.name} with ${sereneCount(p.trackCount, 'song')}.', playlist: p));
    } catch (e) {
      if (!mounted) return;
      SereneHaptics.reject();
      setState(() => _state = const _Idle());
      showSereneMessage(context, errorText(e, "Couldn't read that playlist file."));
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = _state;
    return PageFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: SereneSpace.screenTop),
          PageHeader(title: 'Import from a file', onBack: () => Navigator.of(context).maybePop()),
          SizedBox(height: dp(28)),
          Expanded(
            child: switch (s) {
              _Idle() => ListView(
                padding: EdgeInsets.only(bottom: dp(40)),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                    child: SettingsGroup(
                      children: [
                        NavRow(
                          grouped: true,
                          icon: SereneIcons.queueAdd,
                          title: 'Playlist file',
                          subtitle: 'A .csv (from Exportify), .m3u or .m3u8',
                          onTap: () => _run(ImportFileKind.playlistFile),
                        ),
                        NavRow(
                          grouped: true,
                          icon: SereneIcons.library,
                          title: 'All playlists at once',
                          subtitle: 'The .zip with your Spotify playlists',
                          onTap: () => _run(ImportFileKind.playlistZip),
                        ),
                        NavRow(
                          grouped: true,
                          icon: SereneIcons.clock,
                          title: 'Listening history',
                          subtitle: 'The .zip from Spotify, or its files, or YouTube Music\'s',
                          onTap: () => _run(ImportFileKind.historyFile),
                        ),
                        NavRow(
                          grouped: true,
                          icon: SereneIcons.folder,
                          title: 'History folder',
                          subtitle: 'Select all the export files in a folder',
                          onTap: () => _run(ImportFileKind.historyFolder),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              _Running(:final what) => Padding(
                padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter, vertical: dp(24)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(what, style: SereneType.row),
                    SizedBox(height: dp(20)),
                    SereneSkeleton(child: SereneSkeletonShape.bar(height: dp(14))),
                  ],
                ),
              ),
              _Done(:final text, :final playlist, :final history) => SereneEmptyState(
                message: history ? [text, ?ref.watch(importHistoryProgressProvider).whenOrNull(data: historyProgressText)].join('\n\n') : text,
                actionLabel: history ? 'See each file' : (playlist == null ? 'Done' : 'View playlist'),
                onAction: () {
                  if (history) {
                    final page = HistoryImportProgressPage(read: ref.read(importHistoryProgressFnProvider));
                    pushOnDesktop<void>(page) ??
                        Navigator.of(context).push(MaterialPageRoute<void>(
                          settings: const RouteSettings(name: 'HistoryImportProgressPage'),
                          builder: (_) => page,
                        ));
                  } else if (playlist == null) {
                    Navigator.of(context).maybePop();
                  } else {
                    openPlaylist(context, playlist.id);
                  }
                },
              ),
            },
          ),
        ],
      ),
    );
  }
}
