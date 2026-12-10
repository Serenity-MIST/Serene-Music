/// Library › Albums / Artists beyond what you saved or followed (P7): albums with
/// at least one downloaded or liked song, and artists of the songs you saved, liked
/// or downloaded. Plain functions over lists, so they are easy to test.
library;

import '../../../../../core/bridge/bridge.dart';

/// One extra row: a library entry plus the second line to show ("3 of 12 saved").
class DerivedEntry {
  const DerivedEntry(this.entry, this.note);
  final LibraryEntry entry;
  final String note;
}

/// Albums that have at least one of [songs]. [saved] is the album entries Core
/// already lists (they know the full song count). [verb] fills the note: "3 of 12 saved".
List<DerivedEntry> albumsWithSongs(List<Track> songs, Iterable<LibraryEntry> saved, {required String verb}) {
  final known = <String, Album>{
    for (final e in saved)
      if (e.album != null) e.album!.id: e.album!,
  };
  final have = <String, int>{};
  final first = <String, Track>{};
  for (final t in songs) {
    final id = t.albumId;
    if (id == null || id.isEmpty) continue;
    have[id] = (have[id] ?? 0) + 1;
    first.putIfAbsent(id, () => t);
  }
  final out = <DerivedEntry>[];
  for (final id in have.keys) {
    final t = first[id]!;
    final album =
        known[id] ??
        Album(
          id: id,
          title: (t.albumTitle ?? '').trim().isEmpty ? 'Album' : t.albumTitle!,
          artists: t.artists,
          artistDisplay: t.artistDisplay,
          artworkUrl: t.artworkUrl,
          genres: const [],
        );
    final n = have[id]!;
    final total = album.trackCount;
    final note = total != null && total >= n ? '$n of $total $verb' : '$n $verb';
    out.add(DerivedEntry(LibraryEntry(kind: LibraryEntryKind.album, count: n, album: album), note));
  }
  out.sort((a, b) {
    final c = b.entry.count.compareTo(a.entry.count);
    return c != 0 ? c : a.entry.album!.title.toLowerCase().compareTo(b.entry.album!.title.toLowerCase());
  });
  return out;
}

/// Artists credited on [songs] (first-listed credits, the "feat." ones left out),
/// most songs first. Followed artists in [followed] keep their own entry (with art).
List<DerivedEntry> artistsOfSongs(List<Track> songs, Iterable<LibraryEntry> followed) {
  final byId = <String, LibraryEntry>{
    for (final e in followed)
      if (e.artist != null) e.artist!.id: e,
  };
  final count = <String, int>{};
  final name = <String, String>{};
  for (final t in songs) {
    for (final c in t.artists) {
      if (c.featured || c.artistId.isEmpty) continue;
      count[c.artistId] = (count[c.artistId] ?? 0) + 1;
      name.putIfAbsent(c.artistId, () => c.name);
    }
  }
  final out = <DerivedEntry>[
    for (final id in count.keys)
      DerivedEntry(
        byId[id] ?? LibraryEntry(kind: LibraryEntryKind.artist, count: count[id]!, artist: Artist(id: id, name: name[id]!, genres: const [])),
        count[id] == 1 ? '1 song' : '${count[id]} songs',
      ),
  ];
  out.sort((a, b) {
    final c = (count[b.entry.artist!.id] ?? 0).compareTo(count[a.entry.artist!.id] ?? 0);
    return c != 0 ? c : a.entry.artist!.name.toLowerCase().compareTo(b.entry.artist!.name.toLowerCase());
  });
  return out;
}

/// Followed artists first, then the artists of your songs, then (only when that is
/// still empty) [played] from your listening history.
List<DerivedEntry> allLibraryArtists({
  required Iterable<LibraryEntry> followed,
  required List<Track> songs,
  required List<RecentItem> played,
}) {
  final out = <DerivedEntry>[
    for (final e in followed)
      if (e.artist != null) DerivedEntry(e, 'Artist'),
  ];
  final seen = {for (final d in out) d.entry.artist!.id};
  for (final d in artistsOfSongs(songs, followed)) {
    if (seen.add(d.entry.artist!.id)) out.add(d);
  }
  if (out.isEmpty) {
    for (final r in played) {
      if (r.contextType != ContextType.artist || !seen.add(r.contextId)) continue;
      out.add(DerivedEntry(
        LibraryEntry(
          kind: LibraryEntryKind.artist,
          count: 0,
          artist: Artist(id: r.contextId, name: r.title, artworkUrl: r.artworkUrl, genres: const []),
        ),
        'Played',
      ));
    }
  }
  return out;
}
