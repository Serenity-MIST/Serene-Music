/// Data for the Library "Folders" view of local music: the folder tree from the
/// core and the songs of one folder. Tests override these providers.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart' as b;
import '../../../../../core/bridge/bridge.dart' show LocalFolderNode, LocalTrack;
import '../../../../../core/state/library_changes_provider.dart' show libraryChangedProvider;

/// Every folder that holds local songs (counts include subfolders). An empty
/// list when there is no local music or the core is not up.
final localFoldersTreeProvider = FutureProvider<List<LocalFolderNode>>((ref) async {
  ref.watch(libraryChangedProvider);
  try {
    return await b.localFoldersTree();
  } catch (_) {
    return const <LocalFolderNode>[];
  }
});

/// The local songs inside one folder, subfolders included; all of them for null.
/// Unlike the tree, a failure here is shown (with Try again).
final localTracksProvider = FutureProvider.family<List<LocalTrack>, String?>(
  (ref, folderPath) {
    ref.watch(libraryChangedProvider);
    return b.localTracks(folderPath: folderPath);
  },
);

/// The folder above [path] ('/' and '\' both count), or null at the top.
String? parentPath(String path) {
  var p = path;
  while (p.length > 1 && (p.endsWith('/') || p.endsWith('\\'))) {
    p = p.substring(0, p.length - 1);
  }
  final i = p.lastIndexOf(RegExp(r'[/\\]'));
  if (i <= 0) return null;
  return p.substring(0, i);
}

/// The folders to show at [path] (null = the top): the nodes whose parent is
/// [path]. The top holds every node whose parent is not itself in the tree.
List<LocalFolderNode> childFolders(List<LocalFolderNode> all, String? path) {
  final known = {for (final n in all) n.path};
  return [
    for (final n in all)
      if (path == null
          ? (parentPath(n.path) == null || !known.contains(parentPath(n.path)))
          : parentPath(n.path) == path)
        n,
  ];
}

/// The folders from the top down to [path], for the breadcrumb.
List<LocalFolderNode> trailTo(List<LocalFolderNode> all, String? path) {
  final byPath = {for (final n in all) n.path: n};
  final out = <LocalFolderNode>[];
  var p = path;
  while (p != null && byPath.containsKey(p)) {
    out.insert(0, byPath[p]!);
    p = parentPath(p);
  }
  return out;
}
