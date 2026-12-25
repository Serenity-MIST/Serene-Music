/// Data access for Browse. Screens never call the bridge directly: they go
/// through [BrowseData], so tests can swap in a fake.
library;

import 'dart:convert';

import '../../../core/bridge/bridge.dart';
import '../../../core/bridge/bridge.dart' as b;
import '../you/device_types.dart' show typeBreakdownText;
import 'album_totals.dart';
import 'pages/search/timing.dart';
import 'pages/playlist/cover_source.dart' show coverForCore;

/// Search results in one shape, online or offline.
class SearchView {
  const SearchView({
    this.tracks = const [],
    this.albums = const [],
    this.artists = const [],
    this.localPlaylists = const [],
    this.remotePlaylists = const [],
    this.versions = const [],
    this.offline = false,
    this.pending = const [],
    this.failedSources = const [],
    this.done = true,
  });
  final List<Track> tracks;
  final List<Album> albums;
  final List<Artist> artists;
  final List<Playlist> localPlaylists;
  final List<RemotePlaylist> remotePlaylists;

  /// Remixes, slowed / sped-up, live, acoustic and cover versions ("Other versions" row).
  final List<Track> versions;
  final bool offline;

  /// Streaming search: plugins still being waited for, and whether this is the last update.
  final List<String> pending;

  /// Names of sources that failed or timed out so far (never shrinks); results that did arrive stay.
  final List<String> failedSources;
  final bool done;

  bool get isEmpty =>
      tracks.isEmpty &&
      albums.isEmpty &&
      artists.isEmpty &&
      localPlaylists.isEmpty &&
      remotePlaylists.isEmpty &&
      versions.isEmpty;
}

/// True for a recently played cache song (smart download, reason 'cache'). Promoted songs
/// (smart with any other reason) and manual downloads are not.
bool isCacheDownload(DownloadItem d) => d.origin == DownloadOrigin.smart && d.smartReason == 'cache';

/// Words that mark a song as another version of a song (remix, live, cover...).
final otherVersionPattern = RegExp(
  r'\b(remix|rmx|slowed|reverb|sped[ -]?up|nightcore|live|acoustic|cover|instrumental|unplugged|edit|mix|version|demo|karaoke|8d)\b',
  caseSensitive: false,
);

/// True when a song's title says it is a remix, live, slowed, cover ... version.
bool isOtherVersion(Track t) {
  // Only what's in brackets or after a dash counts ("Song (Live)", "Song - Slowed").
  final m = RegExp(r'[(\[]([^)\]]*)[)\]]|\s[-–—]\s(.*)$').allMatches(t.title);
  return m.any((x) => otherVersionPattern.hasMatch(x.group(1) ?? x.group(2) ?? ''));
}

/// Library view arguments (family key for the provider).
class LibraryQuery {
  const LibraryQuery(this.sort, this.filter);
  final LibrarySort sort;
  final LibraryFilter filter;
  @override
  bool operator ==(Object other) =>
      other is LibraryQuery && other.sort == sort && other.filter == filter;
  @override
  int get hashCode => Object.hash(sort, filter);
}

/// The caption under the week total: "Phone 2 h · PC 53 min" when both a phone and a PC
/// listened, else empty (all phones together are just the total). Never split per phone.
String weekSplitText(List<DeviceTotal> perDevice, List<Device> devices) =>
    typeBreakdownText(perDevice, devices) ?? '';

/// This week's listening time for the Home pill.
class WeekListening {
  const WeekListening({required this.total, required this.split, required this.days});

  /// "6 h 40 min".
  final String total;

  /// "Phone 4 h 55 min · PC 1 h 45 min"; empty when there is one device.
  final String split;

  /// Minutes per day for the last 7 days, oldest first; the last one is today.
  final List<int> days;
}

/// How much of a playlist, album, mix or Liked Songs is on this phone.
class DownloadCount {
  const DownloadCount(this.onPhone, this.total);
  final int onPhone;
  final int total;
  bool get all => total > 0 && onPhone >= total;
  bool get any => onPhone > 0;
}

/// Key for Liked Songs in [BrowseData.downloadCounts].
const likedCountKey = 'liked';

/// A playlist opens offline when at least one of its songs is downloaded or local.
bool playsOffline(Iterable<Track> tracks, Set<String> downloaded) =>
    tracks.any((t) => t.isLocal || downloaded.contains(t.id));

/// No limit: a core call that wants a number gets one no library reaches.
const _everything = 1000000;

/// Plays something from "Recently played" again: a list as a whole, a radio from
/// its seed, a single song by itself.
Future<void> playRecentItem(RecentItem r) async {
  switch (r.contextType) {
    case ContextType.radio:
      final i = r.contextId.indexOf(':');
      final kind = i < 0 ? null : RadioSeedKind.values.asNameMap()[r.contextId.substring(0, i)];
      if (kind == null) throw StateError('unknown radio');
      await b.startRadio(seedKind: kind, seedId: r.contextId.substring(i + 1));
    case ContextType.search || ContextType.local || ContextType.other:
      await b.playTracks(trackIds: [r.contextId], startIndex: 0, context: PlayContext(contextType: r.contextType, title: r.title), shuffle: false);
    default:
      await b.playContext(contextType: r.contextType, contextId: r.contextId, shuffle: false);
  }
}

abstract class BrowseData {
  Future<void> startRadio(RadioSeedKind kind, String id);
  Future<void> playRecent(RecentItem item);
  // Listening and plays (Home pill, Artist page)
  Future<WeekListening?> weekListening();
  Future<int> artistPlays(String artistId);
  Future<Map<String, int>> trackPlays(List<String> trackIds);

  /// Per playlist / album / mix id (and [likedCountKey]): songs on the phone.
  Future<Map<String, DownloadCount>> downloadCounts();

  /// Songs the user hid ("Hidden" tag, greyed in place).
  /// Hidden songs and blocked artists.
  Future<Set<String>> hiddenTrackIds();
  Future<void> removeDownloads(List<String> trackIds);

  /// Downloaded songs that Smart downloads keeps (the rest were saved by hand).
  Future<Set<String>> smartDownloadedIds();

  // Edit playlist
  Future<List<PlaylistItem>> playlistItems(String id);
  Future<void> updatePlaylist(String id, {String? name, String? description});
  Future<void> removePlaylistItems(List<String> itemIds);
  Future<void> movePlaylistItem(String itemId, InsertAt at);
  Future<void> deletePlaylist(String id);
  Future<List<Folder>> folders();
  Future<void> movePlaylistToFolder(String playlistId, String? folderId);

  /// Playlist cover: a picture's file path / URL, or null to go back to the made-up cover.
  Future<void> setPlaylistCover(String id, String? coverUrl);
  Future<Folder> createFolder(String name);
  Future<void> renameFolder(String id, String name);
  Future<void> deleteFolder(String id);

  /// The user's edits to a song, album or artist (field -> value).
  Future<Map<String, Object?>> overrides(EntityType type, String id);
  Future<void> setOverride(EntityType type, String id, String field, Object? value);
  Future<void> clearOverride(EntityType type, String id, String field);

  /// The song with credits filled in from the sources.
  /// Credits of a song (stored, else from the metadata providers; the artists if nothing is known).
  Future<List<Credit>> credits(String id);

  /// Remixes, live, slowed and other versions of a song, already in the library.
  Future<List<TrackVersion>> otherVersions(String trackId);
  Future<Track?> track(String id);

  // Home
  Future<List<RecentItem>> recentlyPlayed(int limit);

  /// Albums / artists you have played, most played first (all time), shaped like recent items.
  /// Counts every play of their songs, wherever it started (an album page, a playlist, Search).
  Future<List<RecentItem>> playedAlbums(int limit);
  Future<List<RecentItem>> playedArtists(int limit);
  Future<List<Mix>> homeMixes();
  Future<List<Playlist>> playlists();
  Future<Set<String>> downloadedIds();
  Future<Set<String>> likedIds();

  /// Ids of playlists with at least one song downloaded or local: offline they open and
  /// play those songs, skipping the rest.
  Future<Set<String>> offlineReadyPlaylists();

  // Search
  Future<SearchView> search(String text, {required bool offline});

  /// The online search in steps: the first update (on-device matches) at once, then one
  /// merged update per finished plugin; the last has done = true. Cancel by dropping it.
  Stream<SearchView> searchUpdates(String text);
  Future<List<String>> recentSearches();
  Future<void> saveRecentSearches(List<String> items);

  // Library
  Future<LibraryView> libraryView(LibrarySort sort, LibraryFilter filter);
  Future<int> likedCount();
  Future<List<Track>> likedTracks();
  Future<List<Track>> downloadedTracks();
  Future<void> pin(EntityType type, String id);
  Future<void> unpin(EntityType type, String id);

  // Detail pages
  Future<AlbumPage?> albumPage(String id);
  Future<ArtistPage?> artistPage(String id);
  Future<Playlist?> playlist(String id);
  Future<List<Track>> playlistTracks(String id);
  Future<Mix?> mix(String id);

  // Mutations
  Future<void> setLiked(String trackId, bool liked);
  Future<void> setAlbumSaved(String albumId, bool saved);
  Future<void> setArtistFollowed(String artistId, bool followed);
  Future<Playlist> saveRemotePlaylist(RemotePlaylist p);
  Future<Playlist> createPlaylist(String name);
  Future<void> addToPlaylist(String playlistId, List<String> trackIds);
  Future<void> hideTrack(String trackId);
  Future<DownloadRequestOutcome> downloadTracks(
    List<String> ids,
    bool allowMobile,
  );
  Future<DownloadRequestOutcome> downloadAlbum(String id, bool allowMobile);
  Future<DownloadRequestOutcome> downloadPlaylist(String id, bool allowMobile);

  // Playback
  Future<void> playTracks(
    List<String> ids,
    int startIndex,
    PlayContext? context,
    bool shuffle,
  );
  Future<void> playContext(
    ContextType type,
    String id, {
    String? startTrackId,
    required bool shuffle,
  });
  Future<void> playNext(List<String> ids);
  Future<void> addToQueue(List<String> ids);
}

const _recentKey = 'recent_searches';

/// "3 of 12" for each album with a downloaded song: [perAlbum] is the downloaded songs per album
/// id, [songCount] asks Core for an album's song count (null = unknown). Each album is asked
/// once per session (R3), at the same time, and an unknown or failed one shows just what we have.
Future<Map<String, DownloadCount>> albumDownloadCounts(Map<String, int> perAlbum, Future<int?> Function(String albumId) songCount) async {
  final totals = await albumTotals.totalsFor(perAlbum.keys, songCount);
  return {for (final e in perAlbum.entries) e.key: DownloadCount(e.value, totals[e.key] ?? e.value)};
}

class BridgeBrowseData implements BrowseData {
  const BridgeBrowseData();

  @override
  Future<WeekListening?> weekListening() async {
    const week = StatsPeriod(kind: StatsPeriodKind.thisWeek);
    final totals = await b.listeningTotals(period: week);
    if (totals.total.ms <= 0) return null;
    // Bars: the last 7 days ending today. Over 7 days each weekday occurs once,
    // so the weekday heatmap gives one value per day; rotate so today is last.
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day).subtract(const Duration(days: 6));
    final heat = await b.listeningHeatmap(
      period: StatsPeriod(kind: StatsPeriodKind.custom, from: from.millisecondsSinceEpoch, to: now.millisecondsSinceEpoch),
    );
    int day(int weekday) => [for (var h = 0; h < 24; h++) heat.minutes[weekday * 24 + h]].fold<int>(0, (a, m) => a + m);
    final today = now.weekday - 1; // 0 = Monday
    final days = [for (var i = 6; i >= 0; i--) day((today - i) % 7)];
    // "Phone" means all your phones together: one line only when more than one kind listened.
    List<Device> devices;
    try {
      devices = await b.devices();
    } catch (_) {
      devices = const [];
    }
    final split = weekSplitText(totals.perDevice, devices);
    return WeekListening(total: totals.total.text, split: split, days: days);
  }

  @override
  Future<int> artistPlays(String artistId) => b.artistPlayCount(artistId: artistId);

  @override
  Future<Map<String, int>> trackPlays(List<String> trackIds) async => {
    for (final p in await b.playCounts(trackIds: trackIds)) p.id: p.plays,
  };

  @override
  Future<Map<String, DownloadCount>> downloadCounts() async {
    final dl = await downloadedIds();
    final out = <String, DownloadCount>{};
    for (final l in await b.listsOnPhone()) {
      out[l.id.isEmpty ? likedCountKey : l.id] = DownloadCount(l.saved, l.total);
    }
    for (final m in await b.homeMixes()) {
      out[m.id] = DownloadCount(m.tracks.where((t) => dl.contains(t.id) || t.isLocal).length, m.tracks.length);
    }
    // Albums: downloaded songs per album; the total comes from the library's song count.
    final perAlbum = <String, int>{};
    for (final t in await downloadedTracks()) {
      final a = t.albumId;
      if (a != null) perAlbum[a] = (perAlbum[a] ?? 0) + 1;
    }
    // The total is the library's own song count (no album page, so no catalog fetch).
    out.addAll(await albumDownloadCounts(perAlbum, (id) => b.albumSongCount(albumId: id)));
    return out;
  }

  @override
  Future<void> startRadio(RadioSeedKind kind, String id) => b.startRadio(seedKind: kind, seedId: id);
  @override
  Future<void> playRecent(RecentItem item) => playRecentItem(item);
  @override
  Future<void> removeDownloads(List<String> trackIds) async {
    for (final id in trackIds) {
      await b.removeDownload(trackId: id);
    }
  }

  @override
  Future<Set<String>> hiddenTrackIds() async => {
    for (final h in await b.hiddenItems())
      if (h.entityType == EntityType.track || h.entityType == EntityType.artist) h.entityId,
  };

  @override
  Future<Set<String>> smartDownloadedIds() async => {
    for (final d in await b.listDownloads(status: DownloadStatus.done))
      if (d.origin == DownloadOrigin.smart) d.trackId,
  };

  @override
  Future<List<PlaylistItem>> playlistItems(String id) => b.playlistItems(playlistId: id);
  @override
  Future<void> updatePlaylist(String id, {String? name, String? description}) async {
    await b.updatePlaylist(
      playlistId: id,
      patch: PlaylistPatch(
        name: name,
        description: (description?.isEmpty ?? true) ? null : description,
        clearDescription: description != null && description.isEmpty,
        clearCoverUrl: false,
      ),
    );
  }

  @override
  Future<void> removePlaylistItems(List<String> itemIds) => b.removePlaylistItems(itemIds: itemIds);
  @override
  Future<void> movePlaylistItem(String itemId, InsertAt at) => b.movePlaylistItem(itemId: itemId, at: at);
  @override
  Future<List<Folder>> folders() => b.folders();
  @override
  Future<void> movePlaylistToFolder(String playlistId, String? folderId) =>
      b.movePlaylistToFolder(playlistId: playlistId, folderId: folderId);

  @override
  Future<void> setPlaylistCover(String id, String? coverUrl) async {
    // The core wants a web address or a plain file path, not a file:// url
    // (imageFor shows both).
    final v = coverForCore(coverUrl);
    await b.setPlaylistCover(playlistId: id, imagePathOrUrl: v);
  }

  @override
  Future<Folder> createFolder(String name) => b.createFolder(name: name);
  @override
  Future<void> renameFolder(String id, String name) => b.renameFolder(folderId: id, name: name);
  @override
  Future<void> deleteFolder(String id) => b.deleteFolder(folderId: id);
  @override
  Future<void> deletePlaylist(String id) => b.deletePlaylist(playlistId: id);

  @override
  Future<Map<String, Object?>> overrides(EntityType type, String id) async => {
    for (final o in await b.metadataOverrides(entityType: type, entityId: id)) o.field: jsonDecode(o.valueJson),
  };
  @override
  Future<void> setOverride(EntityType type, String id, String field, Object? value) =>
      b.setMetadataOverride(entityType: type, entityId: id, field: field, valueJson: jsonEncode(value));
  @override
  Future<void> clearOverride(EntityType type, String id, String field) =>
      b.clearMetadataOverride(entityType: type, entityId: id, field: field);

  @override
  Future<List<Credit>> credits(String id) => b.trackCredits(trackId: id);
  @override
  Future<List<TrackVersion>> otherVersions(String trackId) => b.otherVersions(trackId: trackId, limit: 10);
  @override
  Future<Track?> track(String id) => b.getTrack(trackId: id);

  @override
  Future<List<RecentItem>> recentlyPlayed(int limit) =>
      b.recentlyPlayed(limit: limit);
  @override
  Future<List<RecentItem>> playedAlbums(int limit) async {
    final top = await b.topAlbums(period: const StatsPeriod(kind: StatsPeriodKind.allTime), limit: limit);
    return [
      for (final t in top)
        RecentItem(
          contextType: ContextType.album,
          contextId: t.album.id,
          title: t.album.title,
          subtitle: t.album.artistDisplay,
          artworkUrl: t.album.artworkUrl,
          lastPlayedAt: 0,
        ),
    ];
  }

  @override
  Future<List<RecentItem>> playedArtists(int limit) async {
    final top = await b.topArtists(period: const StatsPeriod(kind: StatsPeriodKind.allTime), limit: limit);
    return [
      for (final t in top)
        RecentItem(contextType: ContextType.artist, contextId: t.artist.id, title: t.artist.name, artworkUrl: t.artist.artworkUrl, lastPlayedAt: 0),
    ];
  }
  @override
  Future<List<Mix>> homeMixes() => b.homeMixes();
  @override
  Future<List<Playlist>> playlists() => b.playlists();

  @override
  Future<Set<String>> downloadedIds() async {
    final items = await b.listDownloads(status: DownloadStatus.done);
    return {for (final d in items) d.trackId};
  }

  @override
  Future<Set<String>> likedIds() async {
    final liked = await b.likedTracks(limit: _everything, offset: 0);
    return {for (final l in liked) l.track.id};
  }

  @override
  Future<Set<String>> offlineReadyPlaylists() async => {
    for (final l in await b.listsOnPhone())
      if (l.saved > 0 && l.id.isNotEmpty) l.id,
  };

  @override
  Future<SearchView> search(String text, {required bool offline}) async {
    if (offline) {
      final r = await b.searchOffline(text: text, limit: 20);
      return SearchView(
        tracks: r.tracks,
        albums: r.albums,
        artists: r.artists,
        localPlaylists: r.playlists,
        offline: true,
      );
    }
    final sw = Stopwatch()..start();
    final r = await b.search(text: text, kinds: SearchKind.values, limit: 20);
    SearchTiming.core(text, sw.elapsedMilliseconds);
    return _fromResults(r);
  }

  /// Core results in the Search shape: titles that name another version go to `versions`.
  SearchView _fromResults(SearchResults r, {List<String> pending = const [], List<String> failed = const [], bool done = true}) {
    final seen = <String>{};
    final versions = [
      for (final t in r.tracks)
        if (isOtherVersion(t) && seen.add(t.id)) t,
    ];
    return SearchView(
      tracks: [for (final t in r.tracks) if (!seen.contains(t.id)) t],
      versions: versions,
      albums: r.albums,
      artists: r.artists,
      remotePlaylists: r.playlists,
      pending: pending,
      failedSources: failed,
      done: done,
    );
  }

  @override
  Stream<SearchView> searchUpdates(String text) async* {
    final sw = Stopwatch()..start();
    await for (final u in b.searchStream(text: text, kinds: SearchKind.values, limit: 20)) {
      if (u.done) SearchTiming.core(text, sw.elapsedMilliseconds);
      yield _fromResults(u.results, pending: u.pendingPlugins, failed: [for (final f in u.failedPlugins) f.pluginName], done: u.done);
    }
  }


  @override
  Future<List<String>> recentSearches() async {
    try {
      final raw = await b.getDeviceSetting(key: _recentKey);
      if (raw == null) return const [];
      return (jsonDecode(raw) as List).cast<String>();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<void> saveRecentSearches(List<String> items) =>
      b.setDeviceSetting(key: _recentKey, valueJson: jsonEncode(items));

  @override
  Future<LibraryView> libraryView(LibrarySort sort, LibraryFilter filter) =>
      b.libraryView(sort: sort, filter: filter);

  @override
  Future<int> likedCount() => b.likedCount();

  @override
  Future<List<Track>> likedTracks() async => [
    for (final l in await b.likedTracks(limit: _everything, offset: 0)) l.track,
  ];

  @override
  Future<List<Track>> downloadedTracks() async {
    final items = await b.listDownloads(status: DownloadStatus.done);
    // A recently played cache song is not a download the person keeps (same rule as Settings).
    return b.getTracks(trackIds: [for (final d in items) if (!isCacheDownload(d)) d.trackId]);
  }

  @override
  Future<void> pin(EntityType type, String id) =>
      b.pinItem(entityType: type, entityId: id);
  @override
  Future<void> unpin(EntityType type, String id) =>
      b.unpinItem(entityType: type, entityId: id);

  @override
  Future<AlbumPage?> albumPage(String id) => b.albumPage(albumId: id);
  @override
  Future<ArtistPage?> artistPage(String id) => b.artistPage(artistId: id);
  @override
  Future<Playlist?> playlist(String id) => b.getPlaylist(playlistId: id);
  @override
  Future<List<Track>> playlistTracks(String id) async => [
    for (final i in await b.playlistItems(playlistId: id)) i.track,
  ];
  @override
  Future<Mix?> mix(String id) => b.getMix(mixId: id);

  @override
  Future<void> setLiked(String trackId, bool liked) =>
      liked ? b.likeTrack(trackId: trackId) : b.unlikeTrack(trackId: trackId);
  @override
  Future<void> setAlbumSaved(String albumId, bool saved) =>
      saved ? b.saveAlbum(albumId: albumId) : b.unsaveAlbum(albumId: albumId);
  @override
  Future<void> setArtistFollowed(String artistId, bool followed) => followed
      ? b.followArtist(artistId: artistId)
      : b.unfollowArtist(artistId: artistId);
  @override
  Future<Playlist> saveRemotePlaylist(RemotePlaylist p) => b.saveRemotePlaylist(
    pluginId: p.pluginId,
    providerRef: p.providerRef,
  );
  @override
  Future<Playlist> createPlaylist(String name) => b.createPlaylist(name: name);
  @override
  Future<void> addToPlaylist(String playlistId, List<String> trackIds) async {
    await b.addToPlaylist(
      playlistId: playlistId,
      trackIds: trackIds,
      at: const InsertAt(kind: InsertAtKind.end),
    );
  }

  @override
  Future<void> hideTrack(String trackId) =>
      b.hideItem(entityType: EntityType.track, entityId: trackId);
  @override
  Future<DownloadRequestOutcome> downloadTracks(
    List<String> ids,
    bool allowMobile,
  ) => b.downloadTracks(trackIds: ids, allowMobile: allowMobile);
  @override
  Future<DownloadRequestOutcome> downloadAlbum(String id, bool allowMobile) =>
      b.downloadAlbum(albumId: id, allowMobile: allowMobile);
  @override
  Future<DownloadRequestOutcome> downloadPlaylist(
    String id,
    bool allowMobile,
  ) => b.downloadPlaylist(playlistId: id, allowMobile: allowMobile);

  @override
  Future<void> playTracks(
    List<String> ids,
    int startIndex,
    PlayContext? context,
    bool shuffle,
  ) async {
    await b.playTracks(
      trackIds: ids,
      startIndex: startIndex,
      context: context,
      shuffle: shuffle,
    );
  }

  @override
  Future<void> playContext(
    ContextType type,
    String id, {
    String? startTrackId,
    required bool shuffle,
  }) async {
    await b.playContext(
      contextType: type,
      contextId: id,
      startTrackId: startTrackId,
      shuffle: shuffle,
    );
  }

  @override
  Future<void> playNext(List<String> ids) async {
    await b.playNext(trackIds: ids);
  }

  @override
  Future<void> addToQueue(List<String> ids) async {
    await b.addToQueue(trackIds: ids);
  }
}
