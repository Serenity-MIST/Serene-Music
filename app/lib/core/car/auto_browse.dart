/// The lists Android Auto shows, and what a tap or "play ..." there does.
/// Everything comes from the phone's own library, so it works with no signal;
/// only a spoken search looks online, and for four seconds at most.
library;

import 'dart:async';

import 'package:audio_service/audio_service.dart';

import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show ContextType, Mix, PlayContext, RecentItem, Track;

/// How many rows one screen in the car holds. Longer lists end in "Show more".
const autoListLimit = 100;

/// Matches a name whatever its capitals and signs.
String _plain(String s) => s.toLowerCase().replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ').trim();

typedef Named = ({String id, String name});

/// Where the lists come from; faked in tests.
class AutoSource {
  const AutoSource();

  Future<List<Track>> liked(int limit) async => [for (final l in await api.likedTracks(limit: limit, offset: 0)) l.track];
  Future<List<({String id, String name, int songs})>> playlists() async => [for (final p in await api.playlists()) (id: p.id, name: p.name, songs: p.trackCount)];
  Future<List<Track>> playlist(String id) async => [for (final i in await api.playlistItems(playlistId: id)) i.track];

  /// Newest first.
  Future<List<Track>> downloads(int limit) async {
    final d = await api.listDownloads(status: api.DownloadStatus.done);
    d.sort((a, b) => (b.completedAt ?? b.requestedAt).compareTo(a.completedAt ?? a.requestedAt));
    final t = await Future.wait([for (final i in d.take(limit)) api.getTrack(trackId: i.trackId)]);
    return t.whereType<Track>().toList();
  }

  /// All of them, newest first.
  Future<List<String>> downloadIds() async {
    final d = await api.listDownloads(status: api.DownloadStatus.done);
    d.sort((a, b) => (b.completedAt ?? b.requestedAt).compareTo(a.completedAt ?? a.requestedAt));
    return [for (final i in d) i.trackId];
  }

  Future<List<Mix>> mixes() => api.homeMixes();
  Future<Mix?> mix(String id) => api.getMix(mixId: id);
  Future<List<RecentItem>> recent(int limit) => api.recentlyPlayed(limit: limit);

  /// Songs, artists and playlists on the phone.
  Future<({List<Track> tracks, List<Named> artists, List<Named> playlists})> offline(String text, int limit) async {
    final r = await api.searchOffline(text: text, limit: limit);
    return (
      tracks: r.tracks,
      artists: [for (final a in r.artists) (id: a.id, name: a.name)],
      playlists: [for (final p in r.playlists) (id: p.id, name: p.name)],
    );
  }

  Future<List<Track>> online(String text, int limit) async => (await api.search(text: text, kinds: const [api.SearchKind.track], limit: limit)).tracks;

  Future<void> playTracks(List<String> ids, int start, PlayContext? context) => api.playTracks(trackIds: ids, startIndex: start, context: context, shuffle: false);
  Future<void> playContext(ContextType type, String id) => api.playContext(contextType: type, contextId: id, shuffle: false);

  /// "Play now": the set for the drive. False when there is none.
  Future<bool> playFresh() async {
    final s = await api.justPlay(driving: true, limit: 50);
    if (s.tracks.isEmpty) return false;
    await playTracks([for (final t in s.tracks) t.id], 0, PlayContext(contextType: ContextType.mix, contextId: 'moment:just_play', title: s.title));
    return true;
  }

  Future<void> resume() => api.resumePlayback(autoplay: true);
}

class AutoBrowser {
  AutoBrowser({this.source = const AutoSource(), this.onlineLimit = const Duration(seconds: 4)});

  final AutoSource source;
  final Duration onlineLimit;

  static const now = 'now', playlists = 'playlists', liked = 'liked', downloads = 'downloads', mixes = 'mixes', recent = 'recents';

  static MediaItem _folder(String id, String title, [String? subtitle]) =>
      MediaItem(id: id, title: title, displaySubtitle: subtitle, playable: false);

  static MediaItem _song(Track t, String list) => MediaItem(
    id: 'song|$list|${t.id}',
    title: t.title,
    artist: t.artistDisplay,
    album: t.albumTitle,
    displaySubtitle: t.artistDisplay,
    duration: t.durationMs == null ? null : Duration(milliseconds: t.durationMs!),
  );

  /// Android Auto shows only the first four as tabs, so "Play now" also leads
  /// to the last two.
  static final roots = [
    _folder(now, 'Play now'),
    _folder(playlists, 'Playlists'),
    _folder(liked, 'Liked'),
    _folder(downloads, 'Downloads'),
    _folder(mixes, 'Mixes'),
    _folder(recent, 'Recent'),
  ];

  /// "more|99|liked": the liked songs from the 100th row on.
  static ({int from, String id}) _page(String id) {
    final m = RegExp(r'^more\|(\d+)\|(.+)$', dotAll: true).firstMatch(id);
    return m == null ? (from: 0, id: id) : (from: int.tryParse(m[1]!) ?? 0, id: m[2]!);
  }

  Future<List<MediaItem>> children(String id) async {
    final page = _page(id);
    try {
      // One row further than this screen, to know if there is more.
      final all = await _children(page.id, page.from + autoListLimit + 1).timeout(const Duration(seconds: 6));
      final rows = all.skip(page.from).toList();
      if (rows.length <= autoListLimit) return rows;
      const shown = autoListLimit - 1;
      return [...rows.take(shown), _folder('more|${page.from + shown}|${page.id}', 'Show more')];
    } catch (_) {
      return const []; // an empty list, never an error on the car's screen
    }
  }

  /// The first [upTo] rows of a list, or all it has.
  Future<List<MediaItem>> _children(String id, int upTo) async {
    switch (id) {
      case AudioService.browsableRootId:
        return roots;
      case AudioService.recentRootId:
        // The phone's own "carry on listening" tile.
        return const [MediaItem(id: 'resume', title: 'Carry on listening')];
      case now:
        return [
          const MediaItem(id: 'fresh', title: 'Play something now', displaySubtitle: 'What fits this moment'),
          const MediaItem(id: 'resume', title: 'Carry on', displaySubtitle: 'The last song'),
          _folder(mixes, 'Mixes'),
          _folder(recent, 'Recent'),
        ];
      case playlists:
        return [for (final p in await source.playlists()) _folder('playlist:${p.id}', p.name, '${p.songs} ${p.songs == 1 ? 'song' : 'songs'}')];
      case mixes:
        return [for (final m in await source.mixes()) _folder('mix:${m.id}', m.title, m.subtitle)];
      case recent:
        return [
          for (final r in await source.recent(upTo))
            MediaItem(id: _playsAsList(r.contextType) ? 'context|${r.contextType.name}|${r.contextId}' : 'song|$recent|${r.contextId}', title: r.title, displaySubtitle: r.subtitle),
        ];
    }
    final songs = await _songs(id, upTo);
    return [
      if (songs.isNotEmpty) MediaItem(id: 'all|$id', title: 'Play all'),
      for (final t in songs.take(upTo)) _song(t, id),
    ];
  }

  /// The core can play these lists again by themselves. Of the others (found by
  /// a search, a file) Recent holds the song.
  static bool _playsAsList(ContextType t) => switch (t) {
    ContextType.album || ContextType.playlist || ContextType.artist || ContextType.liked || ContextType.mix => true,
    _ => false,
  };

  /// Every song of a list, not only the ones that fit on the car's screen.
  Future<List<String>> _ids(String list) async => list == downloads ? source.downloadIds() : [for (final t in await _songs(list)) t.id];

  /// The songs behind a list id.
  Future<List<Track>> _songs(String list, [int upTo = autoListLimit]) async {
    if (list == liked) return source.liked(10000);
    if (list == downloads) return source.downloads(upTo);
    if (list.startsWith('playlist:')) return source.playlist(list.substring(9));
    if (list.startsWith('mix:')) return (await source.mix(list.substring(4)))?.tracks ?? const [];
    return const [];
  }

  PlayContext? _context(String list) {
    if (list == liked) return const PlayContext(contextType: ContextType.liked, title: 'Liked');
    if (list.startsWith('playlist:')) return PlayContext(contextType: ContextType.playlist, contextId: list.substring(9));
    if (list.startsWith('mix:')) return PlayContext(contextType: ContextType.mix, contextId: list.substring(4));
    if (list == downloads) return const PlayContext(contextType: ContextType.other, title: 'Downloads');
    return null;
  }

  MediaItem? item(String id) => roots.where((r) => r.id == id).firstOrNull;

  /// A tap in the car. False when the id means nothing here.
  Future<bool> play(String id) async {
    if (id == 'resume') {
      await source.resume();
      return true;
    }
    if (id == 'fresh' || id == now) return _fresh();
    final parts = id.split('|');
    if (parts.length == 3 && parts[0] == 'context') {
      final type = ContextType.values.where((t) => t.name == parts[1]).firstOrNull;
      if (type == null) return false;
      await source.playContext(type, parts[2]);
      return true;
    }
    final single = parts.length == 3 && parts[0] == 'song';
    final list = parts.length > 1 ? parts[1] : id;
    final ids = await _ids(list);
    final at = single ? ids.indexOf(parts[2]) : 0;
    if (single && at < 0) {
      await source.playTracks([parts[2]], 0, null); // the list changed meanwhile
      return true;
    }
    if (ids.isEmpty) return false;
    await source.playTracks(ids, at, _context(list));
    return true;
  }

  Future<bool> _fresh() async {
    try {
      if (await source.playFresh()) return true;
    } catch (_) {}
    await source.resume();
    return true;
  }

  Future<List<Track>> _online(String text) async {
    try {
      return await source.online(text, 20).timeout(onlineLimit);
    } catch (_) {
      return const [];
    }
  }

  Future<List<MediaItem>> search(String query) async {
    final text = _spoken(query);
    if (text.isEmpty) return const [];
    var tracks = const <Track>[];
    try {
      tracks = (await source.offline(text, 30)).tracks;
    } catch (_) {}
    if (tracks.isEmpty) tracks = await _online(text);
    return [for (final t in tracks.take(autoListLimit)) _song(t, 'search')];
  }

  static String _spoken(String q) => q.trim().replaceFirst(RegExp(r'^(please\s+)?play\s+', caseSensitive: false), '').trim();

  /// "Play Babalwa": a playlist or artist with that very name, else the songs
  /// found on the phone, else online. No words at all means "play something".
  Future<bool> playFromSearch(String query) async {
    final text = _spoken(query);
    if (text.isEmpty || const {'music', 'something', 'some music'}.contains(text.toLowerCase())) return _fresh();
    final want = _plain(text);
    try {
      final r = await source.offline(text, 30);
      final p = r.playlists.where((p) => _plain(p.name) == want).firstOrNull;
      if (p != null) {
        await source.playContext(ContextType.playlist, p.id);
        return true;
      }
      // A song and an artist can share a name: the song wins only when named exactly.
      final songs = [...r.tracks.where((t) => _plain(t.title) == want), ...r.tracks.where((t) => _plain(t.title) != want)];
      final artist = r.artists.where((a) => _plain(a.name) == want).firstOrNull;
      if (artist != null && (songs.isEmpty || _plain(songs.first.title) != want)) {
        final theirs = songs.where((t) => _plain(t.artistDisplay).contains(want)).toList();
        try {
          await source.playContext(ContextType.artist, artist.id);
          return true;
        } catch (_) {
          if (theirs.isNotEmpty) return await _playFound(theirs, text);
        }
      }
      if (songs.isNotEmpty) return await _playFound(songs, text);
    } catch (_) {
      // The library could not answer: online may.
    }
    final found = await _online(text);
    return found.isNotEmpty && await _playFound(found, text);
  }

  Future<bool> _playFound(List<Track> tracks, String text) async {
    await source.playTracks([for (final t in tracks) t.id], 0, PlayContext(contextType: ContextType.search, title: text));
    return true;
  }
}
