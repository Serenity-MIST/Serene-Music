/// Debug-only timing for Search, so the phone can show where the time goes.
/// Time "Redbone" with logcat: `search: first result Xms, all results Yms ("query")`.
library;

import 'package:flutter/foundation.dart';

class SearchTiming {
  SearchTiming._();
  static final _started = <String, Stopwatch>{};
  static final _first = <String, int>{};
  static final _core = <String, int>{};

  /// A new query was set (call once per query).
  static void begin(String query) {
    if (!kDebugMode) return;
    _started[query] = Stopwatch()..start();
    _first.remove(query);
    _core.remove(query);
  }

  /// The core's search answered after [ms].
  static void core(String query, int ms) {
    if (!kDebugMode) return;
    _core[query] = ms;
  }

  /// Something (local, library or online results) was first built; once per query.
  static void firstResult(String query) {
    if (!kDebugMode) return;
    final sw = _started[query];
    if (sw == null) return;
    _first.putIfAbsent(query, () => sw.elapsedMilliseconds);
  }

  /// Local, library and online have all answered; logs once per query.
  static void allResults(String query) {
    if (!kDebugMode) return;
    final sw = _started.remove(query);
    if (sw == null) return;
    final all = sw.elapsedMilliseconds;
    final first = _first.remove(query) ?? all;
    debugPrint('search: first result ${first}ms, all results ${all}ms ("$query")');
    final core = _core.remove(query);
    if (core != null) debugPrint('search: plugin search ${core}ms ("$query")');
  }
}
