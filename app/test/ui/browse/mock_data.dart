// Fake Browse data with exactly the mockups' made-up content (boards 01, 03,
// 05 and the concept video's album page): same titles, numbers and covers.
// Used by the side-by-side compare tests and can be used by widget tests.
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/player/player_providers.dart' show trackPreparerProvider;
import 'package:serene_music/core/state/library_changes_provider.dart' show mixesChangedProvider, playsChangedProvider;
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/helpers.dart' show namedCoverPrefix;
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart' show homeClockProvider;
import 'package:serene_music/ui/mobile/browse/providers.dart';

import 'fakes.dart' show NoopPreparer;

String cv(String name) => '$namedCoverPrefix$name';

ArtistCredit _credit(String name) => ArtistCredit(artistId: 'ar-${_slug(name)}', name: name, featured: false);
String _slug(String s) => s.toLowerCase().replaceAll(RegExp('[^a-z0-9]+'), '-');

int _ms(String mmss) {
  final p = mmss.split(':');
  return (int.parse(p[0]) * 60 + int.parse(p[1])) * 1000;
}

Track mt(String id, String title, String artist, String cover, String length, {String? album, String? albumTitle, int? n}) => Track(
      id: id,
      title: title,
      artists: [_credit(artist)],
      artistDisplay: artist,
      albumId: album,
      albumTitle: albumTitle,
      durationMs: _ms(length),
      trackNumber: n,
      genres: const [],
      credits: const [],
      artworkUrl: cv(cover),
      isLocal: false,
    );

Album ma(String id, String title, String artist, String cover, {int? songs, String year = '2026'}) => Album(
      id: id,
      title: title,
      artists: [_credit(artist)],
      artistDisplay: artist,
      albumType: AlbumType.album,
      releaseDate: year,
      artworkUrl: cv(cover),
      trackCount: songs,
      genres: const [],
    );

Artist mar(String name, String cover) => Artist(id: 'ar-${_slug(name)}', name: name, artworkUrl: cv(cover), genres: const []);

Playlist mp(String id, String name, int songs, String length, String cover, {String? description, String? folder}) {
  final p = length.split(' ');
  final h = length.contains('h') ? int.parse(p[0]) : 0;
  final m = length.contains('h') ? int.parse(p[2]) : int.parse(p[0]);
  return Playlist(
    id: id,
    folderId: folder,
    name: name,
    description: description,
    coverUrl: cv(cover),
    trackCount: songs,
    totalDurationMs: (h * 60 + m) * 60000,
    createdAt: 0,
    updatedAt: 0,
  );
}

Mix mm(String id, MixKind kind, String title, String subtitle, String cover, List<Track> tracks) => Mix(
      id: id,
      kind: kind,
      title: title,
      subtitle: subtitle,
      artworkUrls: [cv(cover)],
      tracks: tracks,
      albums: const [],
      generatedAt: 0,
    );

/// Everything the mockups show, by name.
class MockContent {
  // Artists
  static final mara = mar('Mara Ellis', 'artist');
  static final juno = mar('Juno Vale', 'bloom');
  static final ossie = mar('Ossie Reed', 'lantern');
  static final quiet = mar('The Quiet Hours', 'ember');
  static final linnea = mar('Linnea Park', 'dust');

  // Albums
  static final lowTide = ma('al-low-tide', 'Low Tide', 'Mara Ellis', 'lowTide', songs: 10);
  static final paperBoats = ma('al-paper-boats', 'Paper Boats', 'Mara Ellis', 'mist');
  static final northWindow = ma('al-north-window', 'North Window', 'Mara Ellis', 'north');
  static final dustSongs = ma('al-dust-songs', 'Dust Songs', 'Mara Ellis', 'dust', songs: 9);
  static final driftwoodDays = ma('al-driftwood-days', 'Driftwood Days', 'Juno Vale', 'ember');

  // Songs (album page order: First Light, Salt Air, Drift Line, Harbour Lights)
  static final firstLight = mt('t-first-light', 'First Light', 'Mara Ellis', 'lowTide', '3:48', album: lowTide.id, albumTitle: 'Low Tide', n: 1);
  static final saltAirAlbum = mt('t-salt-air-al', 'Salt Air', 'Mara Ellis', 'lowTide', '4:05', album: lowTide.id, albumTitle: 'Low Tide', n: 2);
  static final driftLine = mt('t-drift-line', 'Drift Line', 'Mara Ellis', 'lowTide', '4:12', album: lowTide.id, albumTitle: 'Low Tide', n: 3);
  static final harbourLights = mt('t-harbour-lights', 'Harbour Lights', 'Mara Ellis', 'lowTide', '3:31', album: lowTide.id, albumTitle: 'Low Tide', n: 4);
  static final greenHour = mt('t-green-hour', 'Green Hour', 'Juno Vale', 'bloom', '4:20');
  static final saltAir = mt('t-salt-air', 'Salt Air', 'Mara Ellis', 'mist', '3:12');
  static final paperLanterns = mt('t-paper-lanterns', 'Paper Lanterns', 'Ossie Reed', 'lantern', '5:02');
  static final longWayRound = mt('t-long-way-round', 'Long Way Round', 'Linnea Park', 'dust', '3:40');
  static final paperBoatsSong = mt('t-paper-boats', 'Paper Boats', 'Mara Ellis', 'mist', '3:55', album: paperBoats.id, albumTitle: 'Paper Boats');
  static final driftLive = mt('t-drift-live', 'Drift Line (Live)', 'Mara Ellis', 'lowTide', '4:51');
  static final driftwood = mt('t-driftwood', 'Driftwood', 'Juno Vale', 'bloom', '3:26');
  static final driftingHome = mt('t-drifting-home', 'Drifting Home', 'Ossie Reed', 'lantern', '4:05');
  static final slowDrift = mt('t-slow-drift', 'Slow Drift', 'Linnea Park', 'dust', '3:58');
  static Track byId(String id) => [firstLight, saltAirAlbum, driftLine, harbourLights, greenHour, saltAir, paperLanterns, longWayRound, paperBoatsSong, driftLive, driftwood, driftingHome, slowDrift]
      .firstWhere((t) => t.id == id, orElse: () => driftLine);

  /// Board 05 playlist rows (the 03 playlist swaps Salt Air/Paper Lanterns for Long Way Round).
  static final playlistRows = [firstLight, driftLine, greenHour, saltAir, paperLanterns, harbourLights];
  static final playlistRows03 = [firstLight, driftLine, greenHour, longWayRound, harbourLights];
  static final albumRows = [firstLight, saltAirAlbum, driftLine, harbourLights];

  // Playlists
  static final lowTideMornings = mp('pl-low-tide-mornings', 'Low tide mornings', 38, '2 h 14 min', 'lowTide', description: 'Slow songs for the first coffee', folder: 'fo-mornings');
  static final nightDrive = mp('pl-night-drive', 'Night drive', 61, '3 h 50 min', 'ember');
  static final rainySunday = mp('pl-rainy-sunday', 'Rainy Sunday', 22, '1 h 21 min', 'mist');
  static final onRepeatList = mp('pl-on-repeat', 'On Repeat', 30, '1 h 52 min', 'bloom');
  static final nightDrift = mp('pl-night-drift', 'Night Drift', 18, '1 h 4 min', 'mist');
  static final driftRadio = mp('pl-drift-radio', 'Drift Radio', 50, '3 h 2 min', 'north');

  // Folders
  static const work = Folder(id: 'fo-work', name: 'Work', createdAt: 0, updatedAt: 0);
  static const evening = Folder(id: 'fo-evening', name: 'Evening', createdAt: 0, updatedAt: 0);
  static const mornings = Folder(id: 'fo-mornings', name: 'Mornings', createdAt: 0, updatedAt: 0);

  // Mixes
  static final daily1 = mm('mx-daily-1', MixKind.daily, 'Daily Mix 1', 'Mara Ellis +4', 'lowTide', [firstLight, driftLine]);
  static final daily2 = mm('mx-daily-2', MixKind.daily, 'Daily Mix 2', 'Ossie Reed +5', 'lantern', [paperLanterns, driftingHome]);
  static final daily3 = mm('mx-daily-3', MixKind.daily, 'Daily Mix 3', 'Quiet Hours +3', 'north', [harbourLights]);
  static final daily4 = mm('mx-daily-4', MixKind.daily, 'Daily Mix 4', 'Juno Vale +4', 'bloom', [greenHour, driftwood]);
  static final onRepeat = mm('mx-on-repeat', MixKind.onRepeat, 'On Repeat', 'Your top 30', 'ember', [driftLine]);
  static final calmMix = mm('mx-calm', MixKind.radio, 'Calm Mix', 'Juno Vale +2', 'bloom', [driftwood]);
  static final releaseRadar = mm('mx-release-radar', MixKind.releaseRadar, 'Release Radar', 'New this week', 'mist', [driftingHome]);
  static final mixes = [daily1, daily2, daily3, daily4, onRepeat, calmMix, releaseRadar];

  /// Songs on the phone (board 05 marks).
  static final downloaded = <String>{
    firstLight.id, driftLine.id, saltAir.id, harbourLights.id, saltAirAlbum.id,
    driftwood.id, slowDrift.id, paperBoatsSong.id,
  };

  /// Board 05 counts: what each collection has on the phone.
  static final counts = <String, DownloadCount>{
    daily1.id: const DownloadCount(2, 2),
    daily2.id: const DownloadCount(0, 2),
    daily3.id: const DownloadCount(1, 1),
    daily4.id: const DownloadCount(0, 2),
    onRepeat.id: const DownloadCount(1, 1),
    calmMix.id: const DownloadCount(1, 1),
    releaseRadar.id: const DownloadCount(0, 1),
    lowTideMornings.id: const DownloadCount(21, 38),
    nightDrive.id: const DownloadCount(0, 61),
    rainySunday.id: const DownloadCount(0, 22),
    nightDrift.id: const DownloadCount(18, 18),
    lowTide.id: const DownloadCount(12, 12),
    dustSongs.id: const DownloadCount(9, 9),
    likedCountKey: const DownloadCount(64, 210),
  };

  static final recent = [
    RecentItem(contextType: ContextType.album, contextId: lowTide.id, title: 'Low Tide', subtitle: 'Mara Ellis', artworkUrl: cv('lowTide'), lastPlayedAt: 4),
    RecentItem(contextType: ContextType.liked, contextId: 'liked', title: 'Liked Songs', artworkUrl: cv('liked'), lastPlayedAt: 3),
    RecentItem(contextType: ContextType.artist, contextId: mara.id, title: 'Mara Ellis', subtitle: 'Artist', artworkUrl: cv('artist'), lastPlayedAt: 2),
    RecentItem(contextType: ContextType.album, contextId: dustSongs.id, title: 'Dust Songs', subtitle: 'Mara Ellis', artworkUrl: cv('dust'), lastPlayedAt: 1),
  ];

  static final library = LibraryView(
    pinned: [
      const LibraryEntry(kind: LibraryEntryKind.liked, count: 210),
      LibraryEntry(kind: LibraryEntryKind.playlist, count: 30, playlist: onRepeatList),
      const LibraryEntry(kind: LibraryEntryKind.folder, count: 3, folder: evening),
      LibraryEntry(kind: LibraryEntryKind.artist, count: 0, artist: mara),
    ],
    items: [
      LibraryEntry(kind: LibraryEntryKind.playlist, count: 38, playlist: lowTideMornings),
      LibraryEntry(kind: LibraryEntryKind.playlist, count: 61, playlist: nightDrive),
      const LibraryEntry(kind: LibraryEntryKind.folder, count: 4, folder: work),
      LibraryEntry(kind: LibraryEntryKind.playlist, count: 22, playlist: rainySunday),
    ],
  );

  /// 14 songs saved on their own (Library "Downloaded songs").
  static final downloadedSongs = [
    for (var i = 0; i < 14; i++) mt('t-own-$i', 'Saved song ${i + 1}', 'Mara Ellis', 'lowTide', '3:30'),
  ];

  static final searchOnline = SearchView(
    tracks: [driftLine, driftLive, driftwood, driftingHome, slowDrift],
    albums: [lowTide, driftwoodDays],
    localPlaylists: [nightDrift, driftRadio],
  );
  static final searchOffline = SearchView(
    tracks: [driftLine, driftwood, slowDrift],
    albums: [lowTide],
    localPlaylists: [nightDrift],
    offline: true,
  );

  static final artistPage = ArtistPage(
    artist: mara,
    topTracks: [firstLight, driftLine, paperBoatsSong],
    albums: [lowTide, paperBoats, northWindow, dustSongs],
    similar: [juno, ossie, quiet, linnea],
    following: false,
  );

  static final plays = <String, int>{firstLight.id: 48, driftLine.id: 41, paperBoatsSong.id: 33};
}

/// [BrowseData] that answers with [MockContent]. Mutations are recorded in [calls].
class MockBrowseData implements BrowseData {
  @override
  Future<void> startRadio(RadioSeedKind kind, String id) async => calls.add('radio:${kind.name}:$id');
  @override
  Future<void> playRecent(RecentItem item) async => calls.add('recent:${item.contextId}');
  @override
  Future<void> removeDownloads(List<String> trackIds) async => calls.add('removeDownloads:${trackIds.length}');
  MockBrowseData({this.playlist03 = false});

  /// Use board 03's playlist (description, 38 of 38 kept by Smart downloads, a hidden song).
  final bool playlist03;
  final calls = <String>[];

  @override
  Future<WeekListening?> weekListening() async =>
      const WeekListening(total: '6 h 40 min', split: 'Phone 4 h 55 min · PC 1 h 45 min', days: [54, 82, 40, 100, 64, 90, 116]);
  @override
  Future<int> artistPlays(String artistId) async => 212;
  @override
  Future<Map<String, int>> trackPlays(List<String> trackIds) async =>
      {for (final id in trackIds) if (MockContent.plays.containsKey(id)) id: MockContent.plays[id]!};
  @override
  Future<Map<String, DownloadCount>> downloadCounts() async => playlist03
      ? {...MockContent.counts, MockContent.lowTideMornings.id: const DownloadCount(38, 38)}
      : MockContent.counts;

  @override
  Future<List<RecentItem>> recentlyPlayed(int limit) async => MockContent.recent;
  @override
  Future<List<RecentItem>> playedAlbums(int limit) async => [for (final r in MockContent.recent) if (r.contextType == ContextType.album) r];
  @override
  Future<List<RecentItem>> playedArtists(int limit) async => [for (final r in MockContent.recent) if (r.contextType == ContextType.artist) r];
  @override
  Future<List<Mix>> homeMixes() async => MockContent.mixes;
  @override
  Future<List<Playlist>> playlists() async =>
      [MockContent.lowTideMornings, MockContent.nightDrive, MockContent.rainySunday, MockContent.onRepeatList];
  @override
  Future<Set<String>> downloadedIds() async => playlist03
      ? {...MockContent.downloaded, for (final t in MockContent.playlistRows03) t.id}
      : MockContent.downloaded;
  @override
  Future<Set<String>> likedIds() async => {MockContent.driftLine.id, MockContent.firstLight.id};
  @override
  Future<Set<String>> offlineReadyPlaylists() async => {MockContent.nightDrift.id};

  @override
  Stream<SearchView> searchUpdates(String text) => Stream.fromFuture(search(text, offline: false));
  @override
  Future<SearchView> search(String text, {required bool offline}) async =>
      offline ? MockContent.searchOffline : MockContent.searchOnline;
  @override
  Future<List<String>> recentSearches() async => const ['low tide'];
  @override
  Future<void> saveRecentSearches(List<String> items) async {}

  @override
  Future<LibraryView> libraryView(LibrarySort sort, LibraryFilter filter) async => MockContent.library;
  @override
  Future<int> likedCount() async => 210;
  @override
  Future<List<Track>> likedTracks() async => MockContent.playlistRows;
  @override
  Future<List<Track>> downloadedTracks() async => MockContent.downloadedSongs;
  @override
  Future<void> pin(EntityType type, String id) async => calls.add('pin:$id');
  @override
  Future<void> unpin(EntityType type, String id) async => calls.add('unpin:$id');

  @override
  Future<AlbumPage?> albumPage(String id) async =>
      AlbumPage(album: MockContent.lowTide, tracks: MockContent.albumRows, saved: false);
  @override
  Future<ArtistPage?> artistPage(String id) async => MockContent.artistPage;
  @override
  Future<Playlist?> playlist(String id) async => MockContent.lowTideMornings;
  @override
  Future<List<Track>> playlistTracks(String id) async => playlist03 ? MockContent.playlistRows03 : MockContent.playlistRows;
  @override
  Future<Mix?> mix(String id) async => MockContent.mixes.firstWhere((m) => m.id == id, orElse: () => MockContent.daily1);

  @override
  Future<Set<String>> hiddenTrackIds() async => {MockContent.longWayRound.id};
  @override
  Future<Set<String>> smartDownloadedIds() async => playlist03 ? {for (final t in MockContent.playlistRows03) t.id} : const {};

  @override
  Future<List<PlaylistItem>> playlistItems(String id) async => [
        for (final (i, t) in [MockContent.firstLight, MockContent.greenHour, MockContent.driftLine, MockContent.paperBoatsSong, MockContent.harbourLights].indexed)
          PlaylistItem(id: 'it-$i', playlistId: id, track: t, addedAt: i),
      ];
  @override
  Future<void> updatePlaylist(String id, {String? name, String? description}) async => calls.add('update:$id:$name:$description');
  @override
  Future<void> removePlaylistItems(List<String> itemIds) async => calls.add('remove:$itemIds');
  @override
  Future<void> movePlaylistItem(String itemId, InsertAt at) async => calls.add('move:$itemId:${at.kind.name}:${at.id}');
  @override
  Future<List<Folder>> folders() async => const [MockContent.work, MockContent.evening, MockContent.mornings];
  @override
  Future<void> movePlaylistToFolder(String playlistId, String? folderId) async => calls.add('folder:$playlistId:$folderId');

  // Covers, folders, edits and credits.
  final edits = <String, Map<String, Object?>>{};
  @override
  Future<void> setPlaylistCover(String id, String? coverUrl) async => calls.add('cover:$id:$coverUrl');
  @override
  Future<Folder> createFolder(String name) async {
    calls.add('newFolder:$name');
    return Folder(id: 'folder-$name', name: name, createdAt: 0, updatedAt: 0);
  }
  @override
  Future<void> renameFolder(String id, String name) async => calls.add('renameFolder:$id:$name');
  @override
  Future<void> deleteFolder(String id) async => calls.add('deleteFolder:$id');
  @override
  Future<void> deletePlaylist(String id) async => calls.add('deletePlaylist:$id');
  @override
  Future<Map<String, Object?>> overrides(EntityType type, String id) async => {...?edits['${type.name}:$id']};
  @override
  Future<void> setOverride(EntityType type, String id, String field, Object? value) async {
    calls.add('edit:${type.name}:$id:$field:$value');
    (edits['${type.name}:$id'] ??= {})[field] = value;
  }
  @override
  Future<void> clearOverride(EntityType type, String id, String field) async {
    calls.add('unedit:${type.name}:$id:$field');
    edits['${type.name}:$id']?.remove(field);
  }
  @override
  Future<List<Credit>> credits(String id) async => const [];
  @override
  Future<List<TrackVersion>> otherVersions(String trackId) async => const [];
  @override
  Future<Track?> track(String id) async => MockContent.byId(id);

  @override
  Future<void> setLiked(String trackId, bool liked) async => calls.add('like:$trackId:$liked');
  @override
  Future<void> setAlbumSaved(String albumId, bool saved) async => calls.add('save:$albumId:$saved');
  @override
  Future<void> setArtistFollowed(String artistId, bool followed) async => calls.add('follow:$artistId:$followed');
  @override
  Future<Playlist> saveRemotePlaylist(RemotePlaylist p) async => MockContent.lowTideMornings;
  @override
  Future<Playlist> createPlaylist(String name) async => MockContent.lowTideMornings;
  @override
  Future<void> addToPlaylist(String playlistId, List<String> trackIds) async => calls.add('add:$playlistId:$trackIds');
  @override
  Future<void> hideTrack(String trackId) async => calls.add('hide:$trackId');
  @override
  Future<DownloadRequestOutcome> downloadTracks(List<String> ids, bool allowMobile) async => _queued;
  @override
  Future<DownloadRequestOutcome> downloadAlbum(String id, bool allowMobile) async => _queued;
  @override
  Future<DownloadRequestOutcome> downloadPlaylist(String id, bool allowMobile) async => _queued;
  static const _queued = DownloadRequestOutcome(queued: 1, alreadyDownloaded: 0, needsMobileConfirmation: false);

  @override
  Future<void> playTracks(List<String> ids, int startIndex, PlayContext? context, bool shuffle) async => calls.add('play:$startIndex');
  @override
  Future<void> playContext(ContextType type, String id, {String? startTrackId, required bool shuffle}) async =>
      calls.add('playContext:${type.name}:$id');
  @override
  Future<void> playNext(List<String> ids) async {}
  @override
  Future<void> addToQueue(List<String> ids) async {}
}

/// Provider overrides for a mockup screen: mock data, network, and Drift Line playing.
List<Override> mockOverrides({bool offline = false, bool playlist03 = false, MockBrowseData? data}) => [
      browseDataProvider.overrideWithValue(data ?? MockBrowseData(playlist03: playlist03)),
      trackPreparerProvider.overrideWithValue(NoopPreparer()),
      playsChangedProvider.overrideWithValue(0),
      mixesChangedProvider.overrideWithValue(0),
      networkKindProvider.overrideWith((ref) => Stream.value(offline ? NetworkKind.none : NetworkKind.wifi)),
      nowPlayingIdProvider.overrideWithValue(MockContent.driftLine.id),
      currentTintProvider.overrideWithValue(const Color(0xFF0F4A55)), // Low Tide
      homeClockProvider.overrideWithValue(() => DateTime(2026, 12, 7, 21, 14)), // the mockups' 21:14
    ];
