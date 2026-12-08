/// What tapping a song in Search plays (setting `search.tapPlays`).
library;

import 'dart:convert';

import '../../../../../core/bridge/bridge.dart';

/// Device setting key. Values: `song`, `album`, `artist` (default `song`).
const searchTapPlaysKey = 'search.tapPlays';

enum SearchTapPlays {
  /// Just that song.
  song,

  /// The song's album, starting at the song.
  album,

  /// The artist's songs, starting at the song.
  artist;

  /// Reads a stored value: JSON text ("album") or the bare word. Anything else is `song`.
  static SearchTapPlays parse(String? raw) {
    if (raw == null) return SearchTapPlays.song;
    var v = raw.trim();
    try {
      final d = jsonDecode(v);
      if (d is String) v = d;
    } catch (_) {}
    return SearchTapPlays.values.firstWhere((m) => m.name == v.toLowerCase(), orElse: () => SearchTapPlays.song);
  }
}

/// What to hand to the player for a tap on [t].
typedef TapPlay = ({List<Track> tracks, PlayContext ctx});

/// The song alone, or its album / first artist as the context. Falls back to the
/// song alone when the song has no album or artist id.
TapPlay tapPlayFor(SearchTapPlays mode, Track t, String query) {
  final song = (tracks: [t], ctx: PlayContext(contextType: ContextType.search, title: 'Search: $query'));
  switch (mode) {
    case SearchTapPlays.song:
      return song;
    case SearchTapPlays.album:
      final id = t.albumId;
      if (id == null || id.isEmpty) return song;
      return (tracks: [t], ctx: PlayContext(contextType: ContextType.album, contextId: id, title: t.albumTitle));
    case SearchTapPlays.artist:
      final a = t.artists.where((a) => a.artistId.isNotEmpty);
      if (a.isEmpty) return song;
      return (tracks: [t], ctx: PlayContext(contextType: ContextType.artist, contextId: a.first.artistId, title: a.first.name));
  }
}
