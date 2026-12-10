/// How many songs each album has, remembered for the session (R3). The download counts need
/// the total for every album that has a downloaded song. They used to ask Core for the whole
/// album page each time a download finished, so an idle phone with a few downloads finishing
/// sent album_page again and again. Now each album is asked about once; an open album page
/// updates its own entry when it loads.
library;

class AlbumTotals {
  final Map<String, int> _known = {};
  final Map<String, Future<void>> _asking = {};

  int? operator [](String id) => _known[id];

  /// Remember what an album page showed.
  void set(String id, int total) => _known[id] = total;

  void clear() {
    _known.clear();
    _asking.clear();
  }

  /// The totals for [ids]. Only ids not seen before are fetched (all at once, each once even
  /// if asked for twice at the same time). A failed or empty fetch leaves that id out.
  Future<Map<String, int>> totalsFor(Iterable<String> ids, Future<int?> Function(String id) fetch) async {
    final want = ids.toSet();
    await Future.wait([
      for (final id in want)
        if (!_known.containsKey(id))
          _asking.putIfAbsent(id, () async {
            try {
              final n = await fetch(id);
              if (n != null) _known[id] = n;
            } catch (_) {
              // Left out: the caller falls back to what it has.
            } finally {
              _asking.remove(id);
            }
          }),
    ]);
    return {
      for (final id in want)
        if (_known[id] != null) id: _known[id]!,
    };
  }
}

/// The one shared memory of album totals.
final albumTotals = AlbumTotals();
