/// Search results as ONE list. The core already merges what the sources found; this is a
/// second, defensive pass on our side (songs: same id, or same title without feat/mix words,
/// overlapping artist names and lengths within 3 s; albums by title + artist; artists by name)
/// and the append-only holder that keeps
/// rows where they are while later updates add to the end.
library;

import '../../../../../core/bridge/bridge.dart';

/// Lower case, no accents, no punctuation, one space between words.
String searchNorm(String s) {
  const from = 'àáâãäåāçćčďèéêëēěìíîïīñňòóôõöøōřśšťùúûüūůýÿžźż';
  const to = 'aaaaaaacccdeeeeeeiiiiinnoooooooorsstuuuuuuyyzzz';
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    final i = from.indexOf(c);
    b.write(i >= 0 ? to[i] : c);
  }
  return b
      .toString()
      .replaceAll('&', ' and ')
      .replaceAll(RegExp(r'[^a-z0-9Ѐ-ӿ぀-ヿ一-鿿\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

/// The title without what only names who is on it or which cut it is: "(feat. X)", "ft. X",
/// "featuring X", "- Original Mix", "(Radio Edit)", "(Remastered 2019)" ... Live, Remix, Slowed
/// and the like stay, they are other songs.
String songTitleKey(String title) {
  var s = title;
  final noise = r'(?:original mix|original version|radio edit|album version|single version|remaster(?:ed)?(?: \d{4})?|official audio|official video|official music video|lyric video|lyrics|audio|explicit)';
  s = s.replaceAll(RegExp(r'[(\[]\s*(?:feat\.?|ft\.?|featuring|with|prod\.?|prod by)\b[^)\]]*[)\]]', caseSensitive: false), ' ');
  s = s.replaceAll(RegExp(r'[(\[]\s*' + noise + r'\s*[)\]]', caseSensitive: false), ' ');
  s = s.replaceAll(RegExp(r'\s[-–—]\s*(?:feat\.?|ft\.?|featuring)\b.*$', caseSensitive: false), ' ');
  s = s.replaceAll(RegExp(r'\s[-–—]\s*' + noise + r'\s*$', caseSensitive: false), ' ');
  s = s.replaceAll(RegExp(r'\s(?:feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false), ' ');
  final k = searchNorm(s);
  return k.isEmpty ? searchNorm(title) : k;
}

final _artistSplit = RegExp(r'\s*(?:,|;|/|&|\+|×|\band\b|\bfeat\.?|\bft\.?|\bfeaturing\b|\bwith\b)\s*|\s+x\s+', caseSensitive: false);

/// The set of normalised artist names on a song, in any order: the credits and the display
/// line, each split on & , x feat and so on. "Kelvin Momo & Babalwa M" and
/// ["Babalwa M", "Kelvin Momo"] give the same set.
Set<String> songArtistSet(Track t) {
  final out = <String>{};
  void take(String s) {
    for (final part in s.split(_artistSplit)) {
      final n = searchNorm(part);
      if (n.isNotEmpty) out.add(n);
    }
  }

  for (final a in t.artists) {
    take(a.name);
  }
  take(t.artistDisplay);
  return out;
}

/// Two rows are the same song when the titles match, the artists overlap and the lengths are
/// within 3 s (or one length is not known).
bool sameSong(Track a, Track b) {
  if (a.id == b.id) return true;
  if (songTitleKey(a.title) != songTitleKey(b.title)) return false;
  if (songArtistSet(a).intersection(songArtistSet(b)).isEmpty) return false;
  final x = a.durationMs, y = b.durationMs;
  if (x == null || y == null || x <= 0 || y <= 0) return true;
  return (x - y).abs() <= 3000;
}

/// The songs of one search, in the order they arrived. Rows already here never move; a later
/// copy of the same song is dropped, or swaps in (same place) when it has art and the one on
/// screen has none.
class TrackList {
  final List<Track> items = [];
  final Map<String, int> _byId = {};

  bool get isEmpty => items.isEmpty;

  void add(Track t) {
    var at = _byId[t.id];
    if (at == null) {
      for (var i = 0; i < items.length; i++) {
        if (sameSong(items[i], t)) {
          at = i;
          break;
        }
      }
    }
    if (at == null) {
      items.add(t);
      at = items.length - 1;
    } else if (!hasArt(items[at].artworkUrl) && hasArt(t.artworkUrl)) {
      items[at] = t;
    }
    _byId.putIfAbsent(t.id, () => at!);
  }

  void addAll(Iterable<Track> all) {
    for (final t in all) {
      add(t);
    }
  }
}

TrackList newTrackList() => TrackList();

/// A cover that is really there (not empty).
bool hasArt(String? url) => url != null && url.trim().isNotEmpty;

/// "Acquiesce - Single" and "Acquiesce" are one album.
String albumKey(Album a) {
  var title = searchNorm(a.title);
  title = title.replaceAll(RegExp(r'\s(single|ep|deluxe|deluxe edition|remastered)$'), '');
  final artist = a.artists.isEmpty ? a.artistDisplay : a.artists.first.name;
  return '$title|${searchNorm(artist.isEmpty ? a.artistDisplay : artist)}';
}

String artistKey(Artist a) => searchNorm(a.name);

/// Rows already on screen never move: [add] appends what is new at the end and, when a
/// later copy of the same thing has real art and the one on screen has none, swaps it in
/// the same place.
class StableList<T> {
  StableList(this._keys, {this.hasArt});

  /// Every key a thing is known by (a hit on any of them means "already here").
  final List<String> Function(T) _keys;
  final bool Function(T)? hasArt;
  final List<T> items = [];
  final Map<String, int> _at = {};

  bool get isEmpty => items.isEmpty;

  void add(T item) {
    final keys = _keys(item);
    int? at;
    for (final k in keys) {
      final i = _at[k];
      if (i != null) {
        at = i;
        break;
      }
    }
    if (at == null) {
      items.add(item);
      at = items.length - 1;
    } else if (hasArt != null && !hasArt!(items[at]) && hasArt!(item)) {
      items[at] = item;
    }
    for (final k in keys) {
      _at.putIfAbsent(k, () => at!);
    }
  }

  void addAll(Iterable<T> all) {
    for (final t in all) {
      add(t);
    }
  }
}


StableList<Album> newAlbumList() => StableList<Album>((a) => ['id:${a.id}', 'key:${albumKey(a)}'], hasArt: (a) => hasArt(a.artworkUrl));

StableList<Artist> newArtistList() => StableList<Artist>((a) => ['id:${a.id}', 'name:${artistKey(a)}'], hasArt: (a) => hasArt(a.artworkUrl));
