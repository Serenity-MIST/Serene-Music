/// Import from a file on the phone (plan #68, #69): a playlist file (.m3u or .m3u8) becomes
/// a playlist of the songs the core can match, and a listening-history export (Spotify's
/// `StreamingHistory*.json`, Google Takeout's `watch-history.json`) adds past plays. Pick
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

enum ImportFileKind { playlistFile, historyFile, historyFolder }

/// Asks the phone for a playlist file's path; null when cancelled. Tests swap it.
final importFilePickerProvider = Provider<Future<String?> Function(ImportFileKind kind)>((ref) => (kind) async {
  final r = await FilePicker.pickFiles(dialogTitle: 'Choose a playlist file');
  return r.isEmpty ? null : r.first.path;
});

/// Asks the phone for one or more history files, or a folder; empty when cancelled.
/// Tests swap it.
final importHistoryPickerProvider = Provider<Future<List<String>> Function(ImportFileKind kind)>((ref) => (kind) async {
  if (kind == ImportFileKind.historyFolder) {
    // The core reads a plain path, so the older call is the one that fits.
    // ignore: deprecated_member_use
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Choose the folder with your history files');
    return [?dir];
  }
  final r = await FilePicker.pickFiles(
    dialogTitle: 'Choose one or more history files',
    type: FileType.custom,
    allowedExtensions: const ['json'],
  );
  return [for (final f in r) ?f.path];
});

final importM3uFnProvider = Provider<Future<b.Playlist> Function(String path)>((ref) => (p) => b.importM3U(path: p));
final importHistoryFnProvider = Provider<Future<b.ImportHistoryResult> Function(String path)>(
  (ref) => (p) => b.importListeningHistory(path: p),
);

/// A short, plain result line for a history import.
String historyResultText(b.ImportHistoryResult r, {int failedFiles = 0}) {
  final unreadable = failedFiles == 0 ? null : '${sereneCount(failedFiles, 'file')} could not be read.';
  if (r.added == 0 && r.unmatched == 0) {
    return ['Nothing new to add. These plays were already in your history.', ?unreadable].join(' ');
  }
  final parts = [
    'Added ${sereneCount(r.added, 'play')} to your history.',
    if (r.unmatched > 0) '${sereneCount(r.unmatched, 'play')} could not be matched to a song.',
    if (r.skipped > 0) '${sereneCount(r.skipped, 'play')} left out as too short or already there.',
    ?unreadable,
  ];
  return parts.join(' ');
}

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
  const _Done(this.text, {this.playlist});
  final String text;
  final b.Playlist? playlist;
}

class ImportFilesPage extends ConsumerStatefulWidget {
  const ImportFilesPage({super.key});
  @override
  ConsumerState<ImportFilesPage> createState() => _ImportFilesPageState();
}

class _ImportFilesPageState extends ConsumerState<ImportFilesPage> {
  _State _state = const _Idle();

  Future<void> _run(ImportFileKind kind) async {
    if (kind == ImportFileKind.playlistFile) return _runPlaylist();
    final List<String> paths;
    try {
      paths = await ref.read(importHistoryPickerProvider)(kind);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't open the file picker.");
      return;
    }
    if (paths.isEmpty || !mounted) return;
    final import = ref.read(importHistoryFnProvider);
    var added = 0, skipped = 0, unmatched = 0, failed = 0;
    Object? lastError;
    for (var n = 0; n < paths.length; n++) {
      if (!mounted) return;
      setState(() => _state = _Running(paths.length == 1
          ? 'Reading your listening history…'
          : 'Reading file ${n + 1} of ${paths.length}…'));
      try {
        final r = await import(paths[n]);
        added += r.added;
        skipped += r.skipped;
        unmatched += r.unmatched;
      } catch (e) {
        // One bad file doesn't stop the rest.
        failed++;
        lastError = e;
      }
    }
    if (!mounted) return;
    if (failed == paths.length) {
      SereneHaptics.reject();
      setState(() => _state = const _Idle());
      showSereneMessage(context, errorText(lastError!, "Couldn't read that history file."));
      return;
    }
    SereneHaptics.confirm();
    final total = b.ImportHistoryResult(added: added, skipped: skipped, unmatched: unmatched);
    setState(() => _state = _Done(historyResultText(total, failedFiles: failed)));
  }

  Future<void> _runPlaylist() async {
    final String? path;
    try {
      path = await ref.read(importFilePickerProvider)(ImportFileKind.playlistFile);
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't open the file picker.");
      return;
    }
    if (path == null || !mounted) return;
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
                          subtitle: 'A .m3u or .m3u8 on your phone',
                          onTap: () => _run(ImportFileKind.playlistFile),
                        ),
                        NavRow(
                          grouped: true,
                          icon: SereneIcons.clock,
                          title: 'Listening history',
                          subtitle: 'One or more Spotify or YouTube Music export files',
                          onTap: () => _run(ImportFileKind.historyFile),
                        ),
                        NavRow(
                          grouped: true,
                          icon: SereneIcons.folder,
                          title: 'History folder',
                          subtitle: 'A folder with several export files',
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
              _Done(:final text, :final playlist) => SereneEmptyState(
                message: text,
                actionLabel: playlist == null ? 'Done' : 'View playlist',
                onAction: () {
                  if (playlist == null) {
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
