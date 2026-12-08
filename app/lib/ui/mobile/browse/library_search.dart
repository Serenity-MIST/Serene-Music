/// "In your library" for Search (plan #8, #10): the core's library search forgives typos
/// and also finds songs by lyrics already read, local file names and credits. It runs on
/// its own, after the main results, so Search never waits for it; any failure leaves the
/// group out.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';

/// A song the library search found and why: "in lyrics", "in the file name", ...
typedef LibraryMatch = ({Track track, String label});

typedef LibrarySearchFn = Future<List<LibraryHit>> Function(String query);
typedef CreditSearchFn = Future<List<Track>> Function(String query);

/// The core calls; tests swap them.
final librarySearchFnProvider = Provider<LibrarySearchFn>((ref) => (q) => searchLibrary(query: q, limit: 0));
final creditSearchFnProvider = Provider<CreditSearchFn>((ref) => (q) => tracksByCredit(nameOrPersonId: q));

/// Plain words for where the words were found.
String matchLabel(SearchMatchField f) => switch (f) {
  SearchMatchField.title => 'in the title',
  SearchMatchField.artist => 'by the artist',
  SearchMatchField.album => 'in the album',
  SearchMatchField.lyrics => 'in lyrics',
  SearchMatchField.file => 'in the file name',
};

/// What the library search finds for [text], closest first, then songs credited to a
/// person with that name. Empty when nothing matches or the core cannot be asked.
final libraryMatchesProvider = FutureProvider.family<List<LibraryMatch>, String>((ref, text) async {
  final out = <LibraryMatch>[];
  final seen = <String>{};
  try {
    final hits = await ref.watch(librarySearchFnProvider)(text).timeout(const Duration(seconds: 5));
    for (final h in hits) {
      if (seen.add(h.track.id)) out.add((track: h.track, label: matchLabel(h.matchedIn)));
    }
  } catch (_) {}
  try {
    final credited = await ref.watch(creditSearchFnProvider)(text).timeout(const Duration(seconds: 5));
    for (final t in credited) {
      if (seen.add(t.id)) out.add((track: t, label: 'in the credits'));
    }
  } catch (_) {}
  return out;
});
