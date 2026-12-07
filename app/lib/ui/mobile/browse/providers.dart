/// Riverpod providers for Browse. All data goes through [browseDataProvider],
/// which tests override with a fake.
library;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/player/player_providers.dart' show playerSnapshotProvider;
import '../../../core/state/conditions.dart' show networkKindFrom;
import '../../../core/state/library_changes_provider.dart' show mixesChangedProvider, playsChangedProvider;
import '../playing/covers.dart' show lookFor;
import 'data.dart';

final browseDataProvider = Provider<BrowseData>(
  (ref) => const BridgeBrowseData(),
);

/// Current network, from connectivity. Tests override this.
final networkKindProvider = StreamProvider<NetworkKind>((ref) async* {
  final c = Connectivity();
  try {
    yield networkKindFrom(await c.checkConnectivity());
  } catch (_) {
    yield NetworkKind.other;
  }
  yield* c.onConnectivityChanged.map(networkKindFrom);
});

/// True only when we know there is no network.
final isOfflineProvider = Provider<bool>(
  (ref) => ref.watch(networkKindProvider).value == NetworkKind.none,
);

final downloadedIdsProvider = FutureProvider<Set<String>>(
  (ref) => ref.watch(browseDataProvider).downloadedIds(),
);
final likedIdsProvider = FutureProvider<Set<String>>(
  (ref) => ref.watch(browseDataProvider).likedIds(),
);

// Home
final recentProvider = FutureProvider<List<RecentItem>>((ref) {
  ref.watch(playsChangedProvider);
  return ref.watch(browseDataProvider).recentlyPlayed(12);
});
final homeMixesProvider = FutureProvider<List<Mix>>((ref) {
  ref.watch(mixesChangedProvider);
  return ref.watch(browseDataProvider).homeMixes();
});
final playlistsProvider = FutureProvider<List<Playlist>>(
  (ref) => ref.watch(browseDataProvider).playlists(),
);
final offlineReadyPlaylistsProvider = FutureProvider<Set<String>>(
  (ref) => ref.watch(browseDataProvider).offlineReadyPlaylists(),
);

// Search
final searchProvider = FutureProvider.family<SearchView, String>((
  ref,
  text,
) {
  final offline = ref.watch(isOfflineProvider);
  return ref.watch(browseDataProvider).search(text, offline: offline);
});
final recentSearchesProvider = FutureProvider<List<String>>(
  (ref) => ref.watch(browseDataProvider).recentSearches(),
);

// Library
final libraryProvider = FutureProvider.family<LibraryView, LibraryQuery>(
  (ref, q) => ref.watch(browseDataProvider).libraryView(q.sort, q.filter),
);
final likedCountProvider = FutureProvider<int>(
  (ref) => ref.watch(browseDataProvider).likedCount(),
);
final likedTracksProvider = FutureProvider<List<Track>>(
  (ref) => ref.watch(browseDataProvider).likedTracks(),
);
final downloadedTracksProvider = FutureProvider<List<Track>>(
  (ref) => ref.watch(browseDataProvider).downloadedTracks(),
);

// Detail pages
final albumPageProvider = FutureProvider.family<AlbumPage?, String>(
  (ref, id) => ref.watch(browseDataProvider).albumPage(id),
);
final artistPageProvider = FutureProvider.family<ArtistPage?, String>(
  (ref, id) => ref.watch(browseDataProvider).artistPage(id),
);
final playlistProvider = FutureProvider.family<Playlist?, String>(
  (ref, id) => ref.watch(browseDataProvider).playlist(id),
);
final playlistTracksProvider = FutureProvider.family<List<Track>, String>(
  (ref, id) => ref.watch(browseDataProvider).playlistTracks(id),
);

/// Credits of a song (Credits sheet).
final creditsProvider = FutureProvider.family<List<Credit>, String>(
  (ref, id) => ref.watch(browseDataProvider).credits(id),
);

/// Other versions of a song (Search "Other versions").
final otherVersionsProvider = FutureProvider.family<List<TrackVersion>, String>(
  (ref, id) => ref.watch(browseDataProvider).otherVersions(id),
);

/// The user's edits to a song, album or artist; key is `track:id`, `album:id` or `artist:id`.
final overridesProvider = FutureProvider.family<Map<String, Object?>, String>((ref, key) {
  final i = key.indexOf(':');
  final type = EntityType.values.byName(key.substring(0, i));
  return ref.watch(browseDataProvider).overrides(type, key.substring(i + 1));
});
final mixProvider = FutureProvider.family<Mix?, String>(
  (ref, id) => ref.watch(browseDataProvider).mix(id),
);

/// Refresh everything that a like, save, download, hide or playlist edit can change.
void refreshBrowse(WidgetRef ref) {
  ref.invalidate(overridesProvider);
  ref.invalidate(downloadedIdsProvider);
  ref.invalidate(likedIdsProvider);
  ref.invalidate(likedCountProvider);
  ref.invalidate(likedTracksProvider);
  ref.invalidate(downloadedTracksProvider);
  ref.invalidate(playlistsProvider);
  ref.invalidate(offlineReadyPlaylistsProvider);
  ref.invalidate(libraryProvider);
  ref.invalidate(albumPageProvider);
  ref.invalidate(artistPageProvider);
  ref.invalidate(playlistProvider);
  ref.invalidate(playlistTracksProvider);
  ref.invalidate(playlistItemsProvider);
  ref.invalidate(downloadCountsProvider);
  ref.invalidate(hiddenTrackIdsProvider);
  ref.invalidate(smartDownloadedIdsProvider);
}

// Listening, plays and download counts
final weekListeningProvider = FutureProvider<WeekListening?>((ref) {
  ref.watch(playsChangedProvider);
  return ref.watch(browseDataProvider).weekListening();
});
final downloadCountsProvider = FutureProvider<Map<String, DownloadCount>>(
  (ref) => ref.watch(browseDataProvider).downloadCounts(),
);
final artistPlaysProvider = FutureProvider.family<int, String>(
  (ref, id) => ref.watch(browseDataProvider).artistPlays(id),
);

/// Plays per song for a list of ids joined with ',' (family keys must compare by value).
final trackPlaysProvider = FutureProvider.family<Map<String, int>, String>(
  (ref, ids) => ref.watch(browseDataProvider).trackPlays(ids.isEmpty ? const [] : ids.split(',')),
);

final hiddenTrackIdsProvider = FutureProvider<Set<String>>(
  (ref) => ref.watch(browseDataProvider).hiddenTrackIds(),
);
final smartDownloadedIdsProvider = FutureProvider<Set<String>>(
  (ref) => ref.watch(browseDataProvider).smartDownloadedIds(),
);

// Edit playlist
final playlistItemsProvider = FutureProvider.family<List<PlaylistItem>, String>(
  (ref, id) => ref.watch(browseDataProvider).playlistItems(id),
);
final foldersProvider = FutureProvider<List<Folder>>(
  (ref) => ref.watch(browseDataProvider).folders(),
);

/// Id of the song playing now (amber row, ring and bars). Tests override this.
final nowPlayingIdProvider = Provider<String?>(
  (ref) => ref.watch(playerSnapshotProvider).value?.track?.id,
);

/// Tint of the playing song's cover; every Browse page fades from it at the top.
/// Tests override this.
final currentTintProvider = Provider<Color>(
  (ref) => lookFor(ref.watch(playerSnapshotProvider).value?.track).tint,
);
