import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/library_changes_provider.dart' show mixesChangedProvider, playsChangedProvider;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/core/player/player_providers.dart' show trackPreparerProvider;
import 'package:serene_music/core/player/track_preparer.dart' show TrackPreparer;
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

Track track(String id, String title, {String artist = 'Mara Ellis', bool local = false, String? album = 'al1'}) => Track(
  id: id,
  title: title,
  artists: [ArtistCredit(artistId: 'ar1', name: artist, featured: false)],
  artistDisplay: artist,
  albumId: album,
  albumTitle: 'Low Tide',
  durationMs: 228000,
  genres: const [],
  credits: const [],
  isLocal: local,
);

Album album(String id, String title) => Album(
  id: id,
  title: title,
  artists: const [],
  artistDisplay: 'Mara Ellis',
  genres: const [],
  releaseDate: '2024-03-01',
);

Playlist fakePlaylist(String id, String name, {int n = 3}) => Playlist(
  id: id,
  name: name,
  trackCount: n,
  totalDurationMs: 600000,
  createdAt: 0,
  updatedAt: 0,
);

Mix mix(String id, String title, MixKind kind) => Mix(
  id: id,
  kind: kind,
  title: title,
  subtitle: 'Mara Ellis and more',
  artworkUrls: const [],
  tracks: [track('t1', 'First Light')],
  albums: const [],
  generatedAt: 0,
);

class FakeData implements BrowseData {
  FakeData({
    this.recent = const [],
    this.mixes = const [],
    this.lists = const [],
    this.downloaded = const {},
    this.ready = const {},
    this.liked = const {},
    this.tracks = const [],
    this.library = const LibraryView(pinned: [], items: []),
    this.searchResult = const SearchView(),
    this.fail = false,
    this.mobileConfirm = false,
    this.coreVersions = const [],
  });
  final List<TrackVersion> coreVersions;

  final List<RecentItem> recent;
  final List<Mix> mixes;
  final List<Playlist> lists;
  final Set<String> downloaded;
  final Set<String> ready;
  final Set<String> liked;
  final List<Track> tracks;
  final LibraryView library;
  final SearchView searchResult;
  final bool fail;
  final bool mobileConfirm;

  final played = <String>[];
  final calls = <String>[];
  @override
  Future<void> startRadio(RadioSeedKind kind, String id) async => calls.add('radio:${kind.name}:$id');
  @override
  Future<void> playRecent(RecentItem item) async => calls.add('recent:${item.contextId}');
  @override
  Future<void> removeDownloads(List<String> trackIds) async => calls.add('removeDownloads:${trackIds.join(',')}');
  bool? lastOffline;

  Future<T> _r<T>(T v) async {
    if (fail) throw Exception('boom');
    return v;
  }

  @override
  Future<List<Credit>> credits(String id) => _r(const <Credit>[]);
  @override
  Future<List<TrackVersion>> otherVersions(String trackId) => _r(coreVersions);
  @override
  Future<WeekListening?> weekListening() => _r(null);
  @override
  Future<Map<String, DownloadCount>> downloadCounts() => _r(const {});
  @override
  Future<List<RecentItem>> recentlyPlayed(int limit) => _r(recent);
  @override
  Future<List<RecentItem>> playedAlbums(int limit) => _r(const <RecentItem>[]);
  @override
  Future<List<RecentItem>> playedArtists(int limit) => _r(const <RecentItem>[]);
  @override
  Future<List<Mix>> homeMixes() => _r(mixes);
  @override
  Future<List<Playlist>> playlists() => _r(lists);
  @override
  Future<Set<String>> downloadedIds() => _r(downloaded);
  @override
  Future<Set<String>> likedIds() => _r(liked);
  @override
  Future<Set<String>> offlineReadyPlaylists() => _r(ready);
  @override
  Stream<SearchView> searchUpdates(String text) => Stream.fromFuture(search(text, offline: false));
  @override
  Future<SearchView> search(String text, {required bool offline}) {
    lastOffline = offline;
    return _r(searchResult);
  }

  @override
  Future<List<String>> recentSearches() => _r(['low tide']);
  @override
  Future<void> saveRecentSearches(List<String> items) async => calls.add('saveRecent:$items');
  @override
  Future<LibraryView> libraryView(LibrarySort sort, LibraryFilter filter) => _r(library);
  @override
  Future<int> likedCount() => _r(liked.length);
  @override
  Future<List<Track>> likedTracks() => _r(tracks);
  @override
  Future<List<Track>> downloadedTracks() => _r(tracks);
  @override
  Future<AlbumPage?> albumPage(String id) => _r(AlbumPage(album: album(id, 'Low Tide'), tracks: tracks, saved: false));
  @override
  Future<ArtistPage?> artistPage(String id) => _r(ArtistPage(
    artist: const Artist(id: 'ar1', name: 'Mara Ellis', genres: []),
    topTracks: tracks,
    albums: [album('al1', 'Low Tide')],
    similar: const [],
    following: false,
  ));
  @override
  Future<Playlist?> playlist(String id) => _r(fakePlaylist(id, 'Low tide mornings', n: tracks.length));
  @override
  Future<List<Track>> playlistTracks(String id) => _r(tracks);
  @override
  Future<Mix?> mix(String id) => _r(mixes.firstWhere((m) => m.id == id));
  @override
  Future<void> setLiked(String trackId, bool liked) async => calls.add('like:$trackId:$liked');
  @override
  Future<void> setAlbumSaved(String albumId, bool saved) async => calls.add('save:$albumId:$saved');
  @override
  Future<void> addToPlaylist(String playlistId, List<String> ids) async => calls.add('add:$playlistId:$ids');
  @override
  Future<void> hideTrack(String trackId) async => calls.add('hide:$trackId');
  @override
  Future<void> addToQueue(List<String> ids) async => calls.add('queue:$ids');
  @override
  Future<void> playNext(List<String> ids) async => calls.add('next:$ids');
  /// Answers downloadTracks (selection tray); the default queues every id.
  DownloadRequestOutcome Function(List<String> ids, bool allowMobile)? onDownloadTracks;
  @override
  Future<DownloadRequestOutcome> downloadTracks(List<String> ids, bool allowMobile) async {
    calls.add('dlTracks:$ids:$allowMobile');
    return onDownloadTracks?.call(ids, allowMobile) ??
        DownloadRequestOutcome(queued: ids.length, alreadyDownloaded: 0, needsMobileConfirmation: false);
  }

  @override
  Future<DownloadRequestOutcome> downloadAlbum(String id, bool allowMobile) async {
    calls.add('dlAlbum:$id:$allowMobile');
    if (mobileConfirm && !allowMobile) {
      return const DownloadRequestOutcome(queued: 0, alreadyDownloaded: 0, needsMobileConfirmation: true);
    }
    return const DownloadRequestOutcome(queued: 3, alreadyDownloaded: 0, needsMobileConfirmation: false);
  }

  @override
  Future<void> playTracks(List<String> ids, int startIndex, PlayContext? context, bool shuffle) async {
    played.add('tracks:$ids:$startIndex:${context?.contextType.name}:$shuffle');
  }

  @override
  Future<void> playContext(ContextType type, String id, {String? startTrackId, required bool shuffle}) async {
    played.add('context:${type.name}:$id:$startTrackId:$shuffle');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

/// Pumps a screen inside the Serene theme with fake data. [offline] sets the network.
Future<void> pumpBrowse(
  WidgetTester tester,
  Widget page, {
  required FakeData data,
  bool offline = false,
  List<Override> extra = const [],
  bool settleFirst = true,
  Override? local,
  Override? preparer,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.7;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        browseDataProvider.overrideWithValue(data),
        playsChangedProvider.overrideWithValue(0),
        mixesChangedProvider.overrideWithValue(0),
        networkKindProvider.overrideWith((ref) => Stream.value(offline ? NetworkKind.none : NetworkKind.wifi)),
        preparer ?? trackPreparerProvider.overrideWithValue(NoopPreparer()),
        local ?? searchLocalProvider.overrideWith((ref, q) async => const SearchView(offline: true)),
        ...extra,
      ],
      child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: page)),
    ),
  );
  if (settleFirst) await settle(tester);
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

/// The overrides [pumpBrowse] adds besides the data and the test's own, for tests that build
/// their own app shell (a different text size, a 360 dp screen).
List<Override> pumpBrowseOverrides({bool offline = false}) => [
  playsChangedProvider.overrideWithValue(0),
  mixesChangedProvider.overrideWithValue(0),
  networkKindProvider.overrideWith((ref) => Stream.value(offline ? NetworkKind.none : NetworkKind.wifi)),
  searchLocalProvider.overrideWith((ref, q) async => const SearchView(offline: true)),
  trackPreparerProvider.overrideWithValue(NoopPreparer()),
];

/// A preparer that does nothing, so a finger going down on a song row needs no player.
class NoopPreparer implements TrackPreparer {
  @override
  void touch(String trackId) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
