/// Finds the page for an artist tap even when the id is missing or unknown to
/// Core (imported songs, name-only credits). Order: the id, then an artist of
/// that name in Core's own search, then a page built from the songs and albums
/// Core finds for that name. Nothing is guessed: if nothing matches, null.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/bridge/bridge.dart';
import '../../../../../core/state/library_changes_provider.dart' show syncedChangedProvider;
import '../../providers.dart';

/// Which artist to open: [id] when known, [name] as the fallback.
class ArtistTarget {
  const ArtistTarget(this.id, [this.name = '']);
  final String id;
  final String name;

  @override
  bool operator ==(Object other) => other is ArtistTarget && other.id == id && other.name == name;
  @override
  int get hashCode => Object.hash(id, name);
}

String _norm(String s) => s.trim().toLowerCase();

bool _credits(List<ArtistCredit> list, String name) => list.any((c) => _norm(c.name) == name);

final artistLookupProvider = FutureProvider.family<ArtistPage?, ArtistTarget>((ref, target) async {
  ref.watch(syncedChangedProvider);
  final data = ref.watch(browseDataProvider);
  if (target.id.isNotEmpty) {
    try {
      final page = await data.artistPage(target.id);
      if (page != null) return page;
    } catch (_) {
      // Name lookup below; with no name there is nothing to fall back to.
      if (target.name.trim().isEmpty) rethrow;
    }
  }
  final name = _norm(target.name);
  if (name.isEmpty) return null;
  final found = await data.search(target.name.trim(), offline: true);
  for (final a in found.artists) {
    if (_norm(a.name) == name && a.id.isNotEmpty && a.id != target.id) {
      final page = await data.artistPage(a.id);
      if (page != null) return page;
    }
  }
  final songs = [for (final t in found.tracks) if (_credits(t.artists, name)) t];
  final albums = [for (final a in found.albums) if (_credits(a.artists, name)) a];
  if (songs.isEmpty && albums.isEmpty) return null;
  final match = found.artists.where((a) => _norm(a.name) == name);
  return ArtistPage(
    artist: match.isNotEmpty ? match.first : Artist(id: '', name: target.name.trim(), genres: const []),
    topTracks: songs.take(10).toList(),
    albums: albums,
    similar: const [],
    following: false,
  );
});
