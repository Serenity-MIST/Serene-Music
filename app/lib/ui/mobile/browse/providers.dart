/// Riverpod providers for Browse. All data goes through [browseDataProvider],
/// which tests override with a fake.
library;

import 'dart:async' show Timer;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/player/player_providers.dart' show playerSnapshotProvider;
import '../../../core/state/conditions.dart' show networkKindFrom;
import '../../../core/state/library_changes_provider.dart' show libraryChangedProvider, likesChangedProvider, mixesChangedProvider, playsChangedProvider, syncedChangedProvider;
import '../../../core/state/downloads_changed.dart' show followDownloads;
import '../playing/covers.dart' show lookFor;
import 'album_totals.dart';
import 'data.dart';
import 'pages/artist/artist_lookup.dart' show artistLookupProvider;
import 'pages/home/played_merge.dart' show mergePlayed;

/// The data layer, read again after anything saved changed (here or on another device).
BrowseData _data(Ref ref) {
  ref.watch(libraryChangedProvider);
  return ref.watch(browseDataProvider);
}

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

/// The same for what a like changes.
BrowseData _likes(Ref ref) {
  ref.watch(likesChangedProvider);
  return _data(ref);
}

/// The same for what a play changes.
BrowseData _plays(Ref ref) {
  ref.watch(playsChangedProvider);
  return _data(ref);
}

final downloadedIdsProvider = FutureProvider<Set<String>>(
  (ref) => followDownloads(ref, _data(ref).downloadedIds),
);
final likedIdsProvider = FutureProvider<Set<String>>(
  (ref) => _likes(ref).likedIds(),
);

// Home
final recentProvider = FutureProvider<List<RecentItem>>((ref) {
  ref.watch(playsChangedProvider);
  return _data(ref).recentlyPlayed(12);
});
final homeMixesProvider = FutureProvider<List<Mix>>((ref) {
  ref.watch(mixesChangedProvider);
  return _data(ref).homeMixes();
});
final playlistsProvider = FutureProvider<List<Playlist>>(
  (ref) => _data(ref).playlists(),
);
final offlineReadyPlaylistsProvider = FutureProvider<Set<String>>(
  (ref) => followDownloads(ref, _data(ref).offlineReadyPlaylists, every: const Duration(seconds: 5)),
);

// Search
/// The online search as a stream: on-device matches at once, then one merged update per
/// finished plugin, the last with `done`. ONE stream per settled query; it is dropped (and
/// the core stops) when the text changes, because nothing watches it any more. Offline it
/// is the on-device search. Never re-run by rebuilds: the key is just the query.
final searchProvider = StreamProvider.autoDispose.family<SearchView, String>((ref, text) {
  final offline = ref.watch(isOfflineProvider);
  final data = ref.watch(browseDataProvider);
  return offline ? Stream.fromFuture(data.search(text, offline: true)) : data.searchUpdates(text);
});

/// The fast on-device search (no plugins), shown at once above the online
/// results. Empty when it fails.
final searchLocalProvider = FutureProvider.family<SearchView, String>((ref, text) async {
  try {
    return await ref.watch(browseDataProvider).search(text, offline: true);
  } catch (_) {
    return const SearchView(offline: true);
  }
});
final recentSearchesProvider = FutureProvider<List<String>>(
  (ref) => ref.watch(browseDataProvider).recentSearches(),
);

// Library
final libraryProvider = FutureProvider.family<LibraryView, LibraryQuery>(
  (ref, q) => _data(ref).libraryView(q.sort, q.filter),
);
final likedCountProvider = FutureProvider<int>(
  (ref) => _likes(ref).likedCount(),
);
final likedTracksProvider = FutureProvider<List<Track>>(
  (ref) => _likes(ref).likedTracks(),
);
final downloadedTracksProvider = FutureProvider<List<Track>>(
  (ref) => followDownloads(ref, _data(ref).downloadedTracks),
);

// Detail pages
/// One fetch per open. It re-reads only when something that really changes an album arrives:
/// a refreshBrowse (a like, save, download or edit), or a sync from another phone, and the sync
/// one waits a second so a burst of them is one read. Plays, downloads finishing and the player
/// never re-read it (R3). A count that differs from the list (26 in the header, 8 songs) is shown
/// as it is; nothing here retries it.
final albumPageProvider = FutureProvider.family<AlbumPage?, String>((ref, id) async {
  final data = ref.watch(browseDataProvider);
  Timer? later;
  ref.onDispose(() => later?.cancel());
  ref.listen(syncedChangedProvider, (_, _) {
    later?.cancel();
    later = Timer(const Duration(seconds: 1), ref.invalidateSelf);
  });
  final page = await data.albumPage(id);
  if (page != null) albumTotals.set(id, page.tracks.length);
  return page;
});
final artistPageProvider = FutureProvider.family<ArtistPage?, String>((ref, id) {
  ref.watch(syncedChangedProvider);
  return ref.watch(browseDataProvider).artistPage(id);
});
final playlistProvider = FutureProvider.family<Playlist?, String>(
  (ref, id) => _data(ref).playlist(id),
);
final playlistTracksProvider = FutureProvider.family<List<Track>, String>(
  (ref, id) => _data(ref).playlistTracks(id),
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
  return _data(ref).overrides(type, key.substring(i + 1));
});
final mixProvider = FutureProvider.family<Mix?, String>(
  (ref, id) => _data(ref).mix(id),
);

/// Refresh everything that a like, save, download, hide or playlist edit can change.
void refreshBrowse(WidgetRef ref) {
  // The page is closed: the lists follow the library by themselves.
  if (!ref.context.mounted) return;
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
  ref.invalidate(artistLookupProvider);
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
  return _data(ref).weekListening();
});
/// The counts need many core calls, so they load after the first frame is on screen
/// (Home never waits for them; the badges fill in).
final downloadCountsProvider = FutureProvider<Map<String, DownloadCount>>((ref) async {
  final data = ref.watch(browseDataProvider);
  return followDownloads(ref, () async {
    await WidgetsBinding.instance.endOfFrame;
    return data.downloadCounts();
  }, every: const Duration(seconds: 5));
});
final artistPlaysProvider = FutureProvider.family<int, String>(
  (ref, id) => _plays(ref).artistPlays(id),
);

/// Plays per song for a list of ids joined with ',' (family keys must compare by value).
final trackPlaysProvider = FutureProvider.family<Map<String, int>, String>(
  (ref, ids) => _plays(ref).trackPlays(ids.isEmpty ? const [] : ids.split(',')),
);

final hiddenTrackIdsProvider = FutureProvider<Set<String>>(
  (ref) => _data(ref).hiddenTrackIds(),
);
final smartDownloadedIdsProvider = FutureProvider<Set<String>>(
  (ref) => followDownloads(ref, _data(ref).smartDownloadedIds),
);

// Edit playlist
final playlistItemsProvider = FutureProvider.family<List<PlaylistItem>, String>(
  (ref, id) => _data(ref).playlistItems(id),
);
final foldersProvider = FutureProvider<List<Folder>>(
  (ref) => _data(ref).folders(),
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

/// Where the queue now playing came from (album, playlist, mix...); null when
/// nothing is playing or the queue has no context. Tests override this.
final playingContextProvider = Provider<PlayContext?>(
  (ref) => ref.watch(playerSnapshotProvider.select((s) => s.value?.queue?.context)),
);

/// True while audio is playing, false when paused (the bars keep still).
/// Tests override this.
final isPlayingProvider = Provider<bool>(
  (ref) => ref.watch(playerSnapshotProvider.select((s) => s.value?.playing ?? false)),
);

/// True when the library has nothing in it yet (Home shows the starter card on a
/// fresh install). Tests override this or the data behind it.
///
/// Cheap first: any liked song or playlist ends the question at once, so a library that
/// has something in it is never loaded in full. Only a library with neither (so, a small
/// one) is read to look for saved albums, artists and folders.
final homeLibraryEmptyProvider = FutureProvider<bool>((ref) async {
  final data = _data(ref);
  if (await data.likedCount() > 0) return false;
  if ((await data.playlists()).isNotEmpty) return false;
  final v = await data.libraryView(LibrarySort.recent, LibraryFilter.all);
  return v.items.isEmpty;
});

/// Home › Albums / Artists. Newest first from the recent list (a longer one than the
/// "Jump back in" shelf reads, which is mostly playlists), then the most played from the
/// stats, which count a play wherever it started. A failed stats read leaves the first part.
Future<List<RecentItem>> _playedOf(Ref ref, ContextType type, Future<List<RecentItem>> Function(BrowseData) top) async {
  ref.watch(playsChangedProvider);
  final data = _data(ref);
  var recent = const <RecentItem>[];
  var most = const <RecentItem>[];
  try {
    recent = [for (final r in await data.recentlyPlayed(60)) if (r.contextType == type) r];
  } catch (_) {}
  try {
    most = await top(data);
  } catch (_) {}
  return [...recent, ...most];
}

final playedAlbumsProvider = FutureProvider<List<RecentItem>>(
  (ref) async => mergePlayed(await _playedOf(ref, ContextType.album, (d) => d.playedAlbums(40))),
);
/// Artists you played. An artist whose picture is really an album cover (the same image as one
/// of the albums you played) gets no picture, so the tile shows the stand-in, never an album cover.
final playedArtistsProvider = FutureProvider<List<RecentItem>>((ref) async {
  final artists = await _playedOf(ref, ContextType.artist, (d) => d.playedArtists(40));
  final albums = await ref.watch(playedAlbumsProvider.future);
  final albumArt = {for (final a in albums) if (a.artworkUrl != null) a.artworkUrl!};
  // The guard first, so a merge keeps the copy with a real artist picture.
  return mergePlayed([
    for (final r in artists)
      r.artworkUrl != null && albumArt.contains(r.artworkUrl)
          ? RecentItem(contextType: r.contextType, contextId: r.contextId, title: r.title, subtitle: r.subtitle, lastPlayedAt: r.lastPlayedAt)
          : r,
  ]);
});
