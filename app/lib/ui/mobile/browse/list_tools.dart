/// Small pure helpers for feature batch 1: accent-blind text matching for
/// in-list search, Library quick filters and album sorts.
library;

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart' show sereneDuration;
import 'pages/library/library_item.dart';

const _from = 'àáâãäåāăąçćčďđèéêëēėęěìíîïīįłñńňòóôõöøōőŕřśšşșťţùúûüūůűųýÿźżžæœß';
const _to = 'aaaaaaaaacccddeeeeeeeeiiiiiilnnnooooooooorrsssssttuuuuuuuuyyzzzaos';

/// Lower-cases and removes accents, so "Beyonce" finds "Beyoncé".
String foldText(String s) {
  final lower = s.toLowerCase();
  final b = StringBuffer();
  for (final r in lower.runes) {
    final c = String.fromCharCode(r);
    final i = _from.indexOf(c);
    b.write(i >= 0 ? _to[i] : c);
  }
  return b.toString().trim();
}

/// Songs whose title, artist or album contains every word typed. Empty text keeps all.
List<Track> filterTracks(List<Track> tracks, String? query) {
  final words = foldText(query ?? '').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return tracks;
  return [
    for (final t in tracks)
      if (_matches(foldText('${t.title} ${t.artistDisplay} ${t.albumTitle ?? ''}'), words)) t,
  ];
}

bool _matches(String hay, List<String> words) => words.every(hay.contains);

/// Library quick filters. One at a time; tap again to clear.
enum QuickFilter {
  downloaded('Downloaded'),
  local('Local'),
  liked('Liked');

  const QuickFilter(this.label);
  final String label;
}

/// Keeps what matches [f] (null keeps everything). Downloaded and Local look at
/// playlists; Liked keeps the Liked Songs entry.
bool passesQuickFilter(
  LibraryItem i,
  QuickFilter? f, {
  required Set<String> downloadedPlaylists,
  required Set<String> localPlaylists,
}) {
  if (f == null) return true;
  return switch (f) {
    QuickFilter.downloaded => i.e.kind == LibraryEntryKind.playlist && downloadedPlaylists.contains(i.id),
    QuickFilter.local => i.e.kind == LibraryEntryKind.playlist && localPlaylists.contains(i.id),
    QuickFilter.liked => i.isLiked,
  };
}

/// Library sort orders the page offers; the first three are the core's.
enum LibrarySortKey {
  recent('Recent', LibrarySort.recent),
  alphabetical('A–Z', LibrarySort.alphabetical),
  creator('Creator', LibrarySort.creator),
  newest('Newest', null),
  mostPlayed('Most played', null);

  const LibrarySortKey(this.label, this.core);
  final String label;

  /// The core sort to ask for; null = ask for Recent and sort here.
  final LibrarySort? core;

  bool get albumsOnly => core == null;
}

/// Albums newest release first (no date last), or most played first. Ties keep
/// their order. Other sorts are returned as they are.
List<LibraryItem> sortAlbums(List<LibraryItem> items, LibrarySortKey key, Map<String, int> plays) {
  if (!key.albumsOnly) return items;
  int cmp(LibraryItem a, LibraryItem b) {
    if (key == LibrarySortKey.mostPlayed) return (plays[b.id] ?? 0).compareTo(plays[a.id] ?? 0);
    final da = a.e.album?.releaseDate ?? '';
    final db = b.e.album?.releaseDate ?? '';
    if (da.isEmpty || db.isEmpty) return da.isEmpty == db.isEmpty ? 0 : (da.isEmpty ? 1 : -1);
    return db.compareTo(da);
  }

  final indexed = [for (var i = 0; i < items.length; i++) (i, items[i])];
  indexed.sort((a, b) {
    final c = cmp(a.$2, b.$2);
    return c != 0 ? c : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// A song's time the natural way ("3:07"), or "" when unknown.
String durationText(int? ms) => ms == null || ms <= 0 ? '' : sereneDuration(Duration(milliseconds: ms));
