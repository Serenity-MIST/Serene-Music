/// Providers for feature batch 1 (in-list search, Library quick filters, album
/// sorts). Kept apart from providers.dart; tests override them.
library;

import 'package:flutter/foundation.dart' show debugPrint, kDebugMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as b;
import '../../../core/bridge/bridge.dart' show PlaylistOrigin, Track, StatsPeriod, StatsPeriodKind;
import '../../../core/state/library_changes_provider.dart' show libraryChangedProvider, playsChangedProvider;
import 'pages/search/tap_plays.dart';
import 'helpers.dart' show normaliseImageUrl;
import 'providers.dart';

/// What is typed in a list's search field, per list key (a playlist id, an album
/// id, "liked"). Null = the field is closed; "" = open and empty.
class ListSearchNotifier extends Notifier<String?> {
  ListSearchNotifier(this.listKey);
  final String listKey;
  @override
  String? build() => null;
  void open() => state ??= '';
  void set(String text) => state = text;
  void close() => state = null;
}

final listSearchProvider = NotifierProvider.family<ListSearchNotifier, String?, String>(ListSearchNotifier.new);

/// Plays per album id over all time, for "Most played". Tests override this.
final albumPlaysProvider = FutureProvider<Map<String, int>>((ref) async {
  ref.watch(libraryChangedProvider);
  ref.watch(playsChangedProvider);
  final top = await b.topAlbums(period: const StatsPeriod(kind: StatsPeriodKind.allTime), limit: 1000);
  return {for (final t in top) t.album.id: t.plays};
});

/// Ids of playlists that hold at least one song from the phone's own files.
/// Tests override this.
final localPlaylistIdsProvider = FutureProvider<Set<String>>((ref) async {
  ref.watch(libraryChangedProvider);
  final data = ref.watch(browseDataProvider);
  final out = <String>{};
  for (final p in await data.playlists()) {
    final items = await data.playlistItems(p.id);
    if (items.any((i) => i.track.isLocal)) out.add(p.id);
  }
  return out;
});

/// Every song file on this phone.
final localSongsProvider = FutureProvider<List<Track>>((ref) async {
  ref.watch(libraryChangedProvider);
  return [for (final l in await b.localTracks()) l.track];
});

/// What a tapped Search result plays, from the device setting `search.tapPlays`.
/// Tests override this.
final searchTapPlaysProvider = FutureProvider<SearchTapPlays>((ref) async {
  try {
    return SearchTapPlays.parse(await b.getDeviceSetting(key: searchTapPlaysKey));
  } catch (_) {
    return SearchTapPlays.song;
  }
});

/// Up to 4 cover links taken from a playlist's songs, for playlists with no cover of
/// their own. Cached per playlist id; it is refreshed whenever the playlist is
/// (every [refreshBrowse] invalidates [playlistProvider], which this watches).
///
/// The core's list skips YouTube video frames ("never preferred over real cover art"), so
/// a playlist of YouTube-matched songs (every Spotify import) gets an empty list and used
/// to show a plain disc. When the core has nothing, the songs' own artwork links fill in
/// (video frames included): a frame is better than a disc. A core failure is rethrown so
/// the provider retries instead of caching "no covers". Tests override this.
final playlistCoverUrlsProvider = FutureProvider.family<List<String>, String>((ref, id) async {
  ref.watch(libraryChangedProvider); // playlists pulled from another phone (covers too)
  ref.watch(playlistProvider(id)); // changes when the playlist does; not awaited
  var fromCore = const <String>[];
  Object? coreError;
  try {
    fromCore = await b.playlistCoverUrls(playlistId: id);
  } catch (e) {
    coreError = e;
    if (kDebugMode) debugPrint('playlist covers: core failed for $id: $e');
  }
  if (fromCore.isNotEmpty) return fromCore;
  final out = <String>[];
  var songs = 0;
  try {
    final tracks = await ref.watch(browseDataProvider).playlistTracks(id);
    songs = tracks.length;
    for (final t in tracks) {
      final u = normaliseImageUrl(t.artworkUrl);
      if (u != null && u.startsWith('http') && !out.contains(u)) out.add(u);
      if (out.length == 4) break;
    }
  } catch (_) {
    if (coreError != null) Error.throwWithStackTrace(coreError, StackTrace.current); // both failed: retry later
  }
  if (kDebugMode) debugPrint('playlist covers: $id core=0 from songs=${out.length} of $songs');
  return out;
});

/// Which of [ids] are already in a playlist (core call). Tests override this.
final songsAlreadyInPlaylistProvider = Provider<Future<List<String>> Function(String playlistId, List<String> ids)>(
  (ref) => (playlistId, ids) => b.songsAlreadyInPlaylist(playlistId: playlistId, trackIds: ids),
);

/// Ids of the playlists that hold a song (core call). Tests override this.
final playlistsContainingProvider = Provider<Future<List<String>> Function(String trackId)>(
  (ref) => (trackId) => b.playlistsContaining(trackId: trackId),
);

/// Where an imported playlist came from, or null for one you made. Tests override this.
final playlistOriginProvider = FutureProvider.family<PlaylistOrigin?, String>((ref, id) async {
  ref.watch(libraryChangedProvider);
  ref.watch(playlistProvider(id)); // refreshed when the playlist is
  try {
    return await b.playlistOrigin(playlistId: id);
  } catch (_) {
    return null;
  }
});
