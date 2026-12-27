/// Recent order for the library and the PC's sidebar: what you press play on goes
/// to the top at once. The core only knows about a play once a song has been heard,
/// so what was started here is remembered until then.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/player/player_providers.dart' show playerSnapshotProvider;
import '../../../core/state/library_changes_provider.dart' show libraryChangedProvider, playsChangedProvider;
import '../../../core/state/private_session_provider.dart';
import 'providers.dart';

const _likedKey = 'liked';

String? _contextKey(PlayContext? c) => switch (c?.contextType) {
  ContextType.liked => _likedKey,
  ContextType.playlist || ContextType.album || ContextType.artist => c!.contextId,
  _ => null,
};

/// When each list was last started on this device since Serene opened, by its id.
class StartedHere extends Notifier<Map<String, int>> {
  @override
  Map<String, int> build() {
    // The queue brought back at the start is paused: it counts once it plays.
    ref.listen(playerSnapshotProvider.select((s) => s.value?.playing == true ? _contextKey(s.value?.queue?.context) : null), (_, key) {
      if (key == null || (ref.read(privateSessionProvider).value ?? false)) return;
      state = {...state, key: DateTime.now().millisecondsSinceEpoch};
    }, fireImmediately: false);
    return const {};
  }
}

final startedHereProvider = NotifierProvider<StartedHere, Map<String, int>>(StartedHere.new);

/// When a list or album was last played on any device, by its id. Only what was
/// played lately is in it.
final lastPlayedProvider = FutureProvider<Map<String, int>>((ref) async {
  ref.watch(playsChangedProvider);
  ref.watch(libraryChangedProvider);
  try {
    final data = ref.watch(browseDataProvider);
    return {for (final r in await data.recentlyPlayed(60)) r.contextType == ContextType.liked ? _likedKey : r.contextId: r.lastPlayedAt.toInt()};
  } catch (_) {
    return const {};
  }
});

/// Moves what was started here into its place in a list that is in Recent order.
class PlayedOrder {
  const PlayedOrder(this.started, this.played);
  final Map<String, int> started, played;

  int _at(String key) {
    final a = started[key] ?? 0, b = played[key] ?? 0;
    return a > b ? a : b;
  }

  /// [items] is newest first. Something started here goes above everything that was
  /// played before it; one played later on another device stays above.
  List<T> sort<T>(List<T> items, String Function(T) key) {
    final moved = [for (final i in items) if ((started[key(i)] ?? 0) > (played[key(i)] ?? 0)) i]..sort((a, b) => _at(key(a)).compareTo(_at(key(b))));
    if (moved.isEmpty) return items;
    final out = [for (final i in items) if (!moved.contains(i)) i];
    for (final m in moved) {
      final at = out.indexWhere((o) => _at(key(o)) < _at(key(m)));
      out.insert(at < 0 ? out.length : at, m);
    }
    return out;
  }

  /// The library in Recent order. What is pinned stays first.
  LibraryView view(LibraryView v) => LibraryView(pinned: v.pinned, items: sort(v.items, entryKey));

  /// Playlists of one folder, last played first.
  List<Playlist> playlists(List<Playlist> lists) {
    final indexed = lists.indexed.toList()
      ..sort((a, b) {
        final c = _at(b.$2.id).compareTo(_at(a.$2.id));
        return c != 0 ? c : a.$1.compareTo(b.$1);
      });
    return [for (final (_, p) in indexed) p];
  }
}

String entryKey(LibraryEntry e) => switch (e.kind) {
  LibraryEntryKind.liked => _likedKey,
  LibraryEntryKind.playlist => e.playlist?.id ?? '',
  LibraryEntryKind.folder => e.folder?.id ?? '',
  LibraryEntryKind.album => e.album?.id ?? '',
  LibraryEntryKind.artist => e.artist?.id ?? '',
};

/// A folder is as recent as the playlist in it that was played last.
Map<String, int> _withFolders(Map<String, int> at, List<Playlist> lists) {
  final out = {...at};
  for (final p in lists) {
    final t = at[p.id];
    if (t == null || p.folderId == null) continue;
    if (t > (out[p.folderId!] ?? 0)) out[p.folderId!] = t;
  }
  return out;
}

final playedOrderProvider = Provider<PlayedOrder>((ref) {
  final lists = ref.watch(playlistsProvider).value ?? const <Playlist>[];
  return PlayedOrder(
    _withFolders(ref.watch(startedHereProvider), lists),
    _withFolders(ref.watch(lastPlayedProvider).value ?? const {}, lists),
  );
});
