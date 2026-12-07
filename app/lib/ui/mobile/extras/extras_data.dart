/// Data access for the extras (import, share, block). Screens go through
/// [ExtrasData] so tests can swap in a fake with [extrasDataProvider].
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as b;
import '../../../core/bridge/bridge.dart'
    show EntityType, ImportEvent, ShareLink;

abstract class ExtrasData {
  /// Streams progress, then one done or failed event.
  Stream<ImportEvent> importPlaylist(String url);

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
