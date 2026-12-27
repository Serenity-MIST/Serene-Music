import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../core/device/device_links.dart' show AudioPermission;
import '../../../design/design.dart';
import 'data_parts.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Shown when no folder picker is built in yet.
const folderPickerMessage = "Choosing a folder isn't ready yet";

const musicAccessDeniedMessage = 'Serene needs music access to scan folders.';
const musicAccessSettingsMessage = 'Allow music access in Android settings to scan folders.';

/// Music sources > Music folders: folders on this phone Serene reads songs from.
/// Add one, remove one, or scan them again. Songs found show up in the library.
class MusicFoldersSection extends ConsumerStatefulWidget {
  const MusicFoldersSection({super.key});
  @override
  ConsumerState<MusicFoldersSection> createState() => _MusicFoldersSectionState();
}

class _MusicFoldersSectionState extends ConsumerState<MusicFoldersSection> {
  bool _scanning = false;

  YouBackend get _b => ref.read(youBackendProvider);

  /// Asks Android for music access. True when granted; otherwise says why not, calmly.
  Future<bool> _musicAccess() async {
    final p = await ref.read(audioPermissionProvider)();
    if (p == AudioPermission.granted) return true;
    if (!mounted) return false;
    if (p == AudioPermission.permanentlyDenied) {
      showSereneMessage(context, musicAccessSettingsMessage, action: 'Settings', onAction: ref.read(openAppSettingsProvider), duration: kSereneMessageLong);
    } else {
      showSereneMessage(context, musicAccessDeniedMessage);
    }
    return false;
  }

  Future<void> _add() async {
    String? path;
    try {
      path = await ref.read(folderPickerProvider)();
    } on FolderPickerMissing {
      if (mounted) showSereneMessage(context, folderPickerMessage);
      return;
    } catch (e) {
      if (mounted) showSereneMessage(context, plainError(e));
      return;
    }
    if (path == null || path.isEmpty || !mounted) return;
    final chosen = path;
    if (!await _musicAccess()) return;
    if (!mounted) return;
    final all = providersOf(context);
    final ok = await guarded(context, () async {
      await _b.addLocalFolder(chosen);
      final r = await _b.scanLocalFolders();
      // Adding a folder starts a scan of its own, which may have found the songs already.
      final done = r.filesSeen > 0 && r.added + r.updated + r.removed == 0;
      if (mounted) showSereneMessage(context, done ? 'Folder added' : describeScan(r));
    });
    if (ok || mounted) all.invalidate(localFoldersProvider);
  }

  Future<void> _remove(api.LocalFolder f) async {
    if (!await confirmSheet(context, 'Remove this folder?', 'The files on your $deviceWord are not touched.', 'Remove')) return;
    if (!mounted) return;
    final all = providersOf(context);
    await guarded(context, () => _b.removeLocalFolder(f.path), done: 'Folder removed');
    all.invalidate(localFoldersProvider);
  }

  Future<void> _rescan() async {
    if (_scanning) return;
    setState(() => _scanning = true);
    if (!await _musicAccess()) {
      if (mounted) setState(() => _scanning = false);
      return;
    }
    if (!mounted) return;
    final all = providersOf(context);
    await guarded(context, () async {
      final r = await _b.scanLocalFolders();
      if (mounted) showSereneMessage(context, describeScan(r));
    });
    if (mounted) setState(() => _scanning = false);
    all.invalidate(localFoldersProvider);
  }

  @override
  Widget build(BuildContext context) {
    final folders = ref.watch(localFoldersProvider).value ?? const <api.LocalFolder>[];
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      DataLabel('Music folders${folders.isEmpty ? '' : ' · ${folders.length}'}'),
      DataGroup(children: [
        for (final f in folders)
          DataItem(
            key: ValueKey('folder:${f.path}'),
            leading: const DataIcon(SereneIcons.folder),
            title: folderName(f.path),
            subtitle: '${f.fileCount} ${f.fileCount == 1 ? 'song' : 'songs'} · ${f.path}',
            oneLine: true,
            trailing: DataTag('Remove', key: ValueKey('removeFolder:${f.path}'), tone: DataTagTone.ghost, onTap: () => _remove(f)),
          ),
        if (folders.isEmpty) const DataItem(title: 'No music folders yet', subtitle: 'Add a folder of songs on this $deviceWord.'),
        DataItem(key: const Key('addFolder'), leading: const DataIcon(SereneIcons.folderPlus), title: 'Add folder', onTap: _add),
        if (folders.isNotEmpty)
          DataItem(key: const Key('rescanFolders'), leading: const DataIcon(SereneIcons.refresh), title: _scanning ? 'Scanning...' : 'Scan again', onTap: _rescan),
      ]),
    ]);
  }
}

/// Last part of a folder path ("/storage/emulated/0/Music" gives "Music").
String folderName(String path) {
  final parts = path.split(RegExp(r'[\\/]')).where((p) => p.isNotEmpty);
  return parts.isEmpty ? path : parts.last;
}

/// What a scan found, in a calm line. Seeing no files at all usually means Android
/// has not given the app access to the music yet.
String describeScan(api.ScanReport r) {
  // Access is asked for before every scan, so seeing nothing means the folder is empty.
  if (r.filesSeen == 0 && r.added + r.updated + r.removed == 0) return 'No songs found in this folder.';
  return r.added + r.updated + r.removed == 0 ? 'Nothing new found' : 'Found ${r.added} new, ${r.updated} updated, ${r.removed} gone';
}

/// Library and files > Music folders: the folders on this phone Serene reads songs from.
class MusicFoldersPage extends StatelessWidget {
  const MusicFoldersPage({super.key});

  @override
  Widget build(BuildContext context) => const DataFrame(
    title: 'Music folders',
    subtitle: 'Choose the folders Serene reads.',
    children: [MusicFoldersSection()],
  );
}
