/// Home › Albums / Artists: one entry per album or artist. The recent list and the most-played
/// stats can name the same thing twice, with one id or with two ids Core never merged. Same id
/// is one; so is the same normalised key (albums: title + artist with "(Deluxe)", "- Single",
/// "EP" and "Remastered" dropped; artists: the name), using the Search normalisers. The first
/// one keeps its place and its name; a later copy only adds a picture when the first has none.
library;

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import '../../../../../core/bridge/bridge.dart';
import '../../../../../diagnostics/app_log.dart';
import '../search/merge.dart' show albumKey, hasArt, searchNorm;

/// Where a merge of two different ids is written (the app log, so it shows in release builds).
/// Each pair is written once per session. Tests swap the sink.
@visibleForTesting
void Function(String line) mergeLogSink = (line) {
  debugPrint(line);
  AppLog.line('home', line);
};
final _loggedPairs = <String>{};

@visibleForTesting
void resetMergeLog() => _loggedPairs.clear();

String _key(RecentItem r) => r.contextType == ContextType.artist
    ? searchNorm(r.title)
    : albumKey(Album(id: '', title: r.title, artists: const [], artistDisplay: r.subtitle ?? '', genres: const []));

List<RecentItem> mergePlayed(List<RecentItem> items) {
  final out = <RecentItem>[];
  final at = <String, int>{};
  for (final r in items) {
    final keys = ['id:${r.contextType.name}:${r.contextId}', 'key:${r.contextType.name}:${_key(r)}'];
    int? i;
    for (final k in keys) {
      i = at[k];
      if (i != null) break;
    }
    if (i == null) {
      out.add(r);
      i = out.length - 1;
    } else {
      final kept = out[i];
      if (kept.contextId != r.contextId) {
        // Two library rows for one thing: the ids Core should merge. Once per pair per session.
        if (_loggedPairs.add('${r.contextType.name}|${kept.contextId}|${r.contextId}')) {
          mergeLogSink('home merge ${r.contextType.name}: ${kept.contextId} <- ${r.contextId} (${r.title})');
        }
      }
      // The first one keeps its name and place; a later copy only adds a picture it lacks.
      if (!hasArt(kept.artworkUrl) && hasArt(r.artworkUrl)) {
        out[i] = RecentItem(contextType: kept.contextType, contextId: kept.contextId, title: kept.title, subtitle: kept.subtitle, artworkUrl: r.artworkUrl, lastPlayedAt: kept.lastPlayedAt);
      }
    }
    for (final k in keys) {
      at.putIfAbsent(k, () => i!);
    }
  }
  return out;
}
