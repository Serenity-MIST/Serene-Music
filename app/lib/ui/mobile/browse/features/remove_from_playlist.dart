/// "Remove from this playlist": takes a song out at once, with an Undo that puts it back in its place.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../data.dart';
import '../providers.dart';

Future<void> removeFromPlaylist(BuildContext context, WidgetRef ref, String playlistId, Track track) async {
  final data = ref.read(browseDataProvider);
  // The row this came from is gone after the removal, so Undo must not lean on it.
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = Navigator.of(context, rootNavigator: true).context;
  void refresh() {
    container.invalidate(playlistItemsProvider(playlistId));
    container.invalidate(playlistTracksProvider(playlistId));
    container.invalidate(playlistProvider(playlistId));
    container.invalidate(playlistsProvider);
  }

  try {
    final before = await data.playlistItems(playlistId);
    final gone = [for (final i in before) if (i.track.id == track.id) i.id];
    if (gone.isEmpty) return;
    await data.removePlaylistItems(gone);
    refresh();
    SereneHaptics.confirm();
    if (!messenger.mounted) return;
    showSereneMessage(messenger, 'Removed ${track.title}', action: 'Undo', onAction: () async {
      try {
        await _putBack(data, playlistId, before, gone.toSet());
      } catch (_) {
        if (messenger.mounted) showSereneMessage(messenger, "Couldn't put it back.");
      }
      refresh();
    });
  } catch (_) {
    SereneHaptics.reject();
    if (messenger.mounted) showSereneMessage(messenger, "Couldn't remove the song.");
  }
}

/// Adds the removed songs again, each behind the song it stood behind before.
Future<void> _putBack(BrowseData data, String playlistId, List<PlaylistItem> before, Set<String> gone) async {
  String? previous;
  for (final item in before) {
    if (!gone.contains(item.id)) {
      previous = item.id;
      continue;
    }
    await data.addToPlaylist(playlistId, [item.track.id]);
    final now = await data.playlistItems(playlistId);
    if (now.isEmpty) return;
    final added = now.last.id;
    if (previous != null && now.any((i) => i.id == previous)) {
      await data.movePlaylistItem(added, InsertAt(kind: InsertAtKind.after, id: previous));
    } else if (previous == null && now.length > 1) {
      await data.movePlaylistItem(added, InsertAt(kind: InsertAtKind.before, id: now.first.id));
    }
    previous = added;
  }
}
