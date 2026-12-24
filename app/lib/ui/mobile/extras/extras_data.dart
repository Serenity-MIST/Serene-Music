/// Data access for the extras (import, share, block). Screens go through
/// [ExtrasData] so tests can swap in a fake with [extrasDataProvider].
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as b;
import '../../../core/bridge/bridge.dart'
    show EntityType, ImportEvent, ImportPreview, RunningImport, ShareLink, ZippedPlaylist;

abstract class ExtrasData {
  /// Streams progress, then one done or failed event.
  Stream<ImportEvent> importPlaylist(String url);

  /// The same from a playlist file (.csv).
  Stream<ImportEvent> importPlaylistFile(String path);

  /// The playlists in a zip of playlist files.
  Future<List<ZippedPlaylist>> zippedPlaylists(String path);

  /// Imports these files of the zip in the background; how many started.
  Future<int> importZippedPlaylists(String path, List<String> files);

  /// What a link holds, before importing it.
  Future<ImportPreview> previewImport(String url);

  /// Imports still going, watched or not.
  Future<List<RunningImport>> runningImports();

  /// Public web links for a song, album, artist or imported playlist.
  Future<List<ShareLink>> shareLinks(EntityType type, String id);

  Future<bool> isHidden(EntityType type, String id);
  Future<void> hide(EntityType type, String id);
  Future<void> unhide(EntityType type, String id);
}

class BridgeExtrasData implements ExtrasData {
  const BridgeExtrasData();

  @override
  Stream<ImportEvent> importPlaylist(String url) => b.importPlaylist(url: url);

  @override
  Stream<ImportEvent> importPlaylistFile(String path) => b.importPlaylistFile(path: path);

  @override
  Future<List<ZippedPlaylist>> zippedPlaylists(String path) => b.zippedPlaylists(path: path);

  @override
  Future<int> importZippedPlaylists(String path, List<String> files) =>
      b.importZippedPlaylists(path: path, files: files);

  @override
  Future<ImportPreview> previewImport(String url) => b.previewImport(url: url);

  @override
  Future<List<RunningImport>> runningImports() => b.runningImports();

  @override
  Future<List<ShareLink>> shareLinks(EntityType type, String id) =>
      b.shareLinks(entityType: type, entityId: id);

  @override
  Future<bool> isHidden(EntityType type, String id) async {
    final all = await b.hiddenItems();
    return all.any((h) => h.entityType == type && h.entityId == id);
  }

  @override
  Future<void> hide(EntityType type, String id) =>
      b.hideItem(entityType: type, entityId: id);

  @override
  Future<void> unhide(EntityType type, String id) =>
      b.unhideItem(entityType: type, entityId: id);
}

final extrasDataProvider = Provider<ExtrasData>(
  (ref) => const BridgeExtrasData(),
);
