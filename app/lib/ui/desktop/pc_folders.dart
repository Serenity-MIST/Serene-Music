/// What you can do with a folder of playlists.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../../design/desktop/pc_kit.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/providers.dart';
import 'pc_dialogs.dart';

/// [onGone] runs when the folder has another name or is gone, for a page that shows it.
List<PcMenuItem?> folderMenu(BuildContext context, WidgetRef ref, Folder f, {bool open = true, VoidCallback? onGone}) => [
  if (open) PcMenuItem(SereneIcons.folder, 'Open folder', () => openFolder(context, f)),
  PcMenuItem(SereneIcons.plus, 'New playlist here', () => newPlaylist(context, ref, folder: f)),
  null,
  PcMenuItem(SereneIcons.edit, 'Rename', () async {
    final name = await askName(context, title: 'Rename folder', action: 'Rename', initial: f.name);
    if (name == null || name == f.name || !context.mounted) return;
    await _change(context, ref, () => ref.read(browseDataProvider).renameFolder(f.id, name), "Couldn't rename ${f.name}.", onGone);
  }),
  PcMenuItem(SereneIcons.trash, 'Delete', () async {
    final yes = await showSereneDialog<bool>(
      context,
      semanticLabel: 'Delete folder',
      builder: (c) => SereneDialogScaffold(
        title: 'Delete “${f.name}”?',
        subtitle: 'Its playlists move back to your library.',
        actions: [
          SereneDialogAction('Delete', () => Navigator.pop(c, true)),
          SereneDialogAction('Cancel', () => Navigator.pop(c, false), kind: SereneDialogActionKind.secondary),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    await _change(context, ref, () => ref.read(browseDataProvider).deleteFolder(f.id), "Couldn't delete ${f.name}.", onGone);
  }),
];

Future<void> _change(BuildContext context, WidgetRef ref, Future<void> Function() run, String failed, VoidCallback? onGone) async {
  try {
    await run();
    ref.invalidate(foldersProvider);
    refreshBrowse(ref);
    onGone?.call();
  } catch (_) {
    if (context.mounted) showSereneMessage(context, failed);
  }
}
