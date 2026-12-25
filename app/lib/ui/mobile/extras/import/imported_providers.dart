/// Core calls for "already imported" (plan #6). Tests override these.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/state/library_changes_provider.dart' show libraryChangedProvider;
import '../../../../core/bridge/bridge.dart' as b;
import '../../../../core/bridge/bridge.dart' show ImportedPlaylistInfo, UpdateResult;

/// The Serene playlist already imported from this link, or null. The link alone is
/// enough for the core to find it, so the plugin id is left empty.
final importedForLinkProvider = FutureProvider.family<ImportedPlaylistInfo?, String>((ref, url) async {
  ref.watch(libraryChangedProvider);
  try {
    return await b.importedPlaylistFor(pluginId: '', url: url);
  } catch (_) {
    return null;
  }
});

/// Fetches the source again and adds only the songs that are new.
final updateImportedProvider = Provider<Future<UpdateResult> Function(String playlistId)>(
  (ref) => (playlistId) => b.updateImportedPlaylist(playlistId: playlistId),
);

/// "Added 3 new songs" or "Already up to date".
String updateMessage(int added) => added <= 0 ? 'Already up to date' : 'Added $added new ${added == 1 ? 'song' : 'songs'}';
