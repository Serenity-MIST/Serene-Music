/// Word timings for the current lyric line (#38). Loaded once per song; the
/// loader is a provider so tests can swap it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/bridge/bridge.dart' show LyricLineWords, LyricWord;

typedef LyricWordsLoader = Future<List<LyricLineWords>> Function(String trackId);

final lyricWordsLoaderProvider = Provider<LyricWordsLoader>((ref) => (id) => api.lyricWords(trackId: id));

/// Word timings of [trackId]'s lyrics, keyed by the line's start time (ms).
/// Empty when the lyrics have no word timings (or they could not be read);
/// the lyrics then highlight whole lines.
final lyricWordsProvider = FutureProvider.autoDispose.family<Map<int, List<LyricWord>>, String>((ref, trackId) async {
  try {
    final lines = await ref.read(lyricWordsLoaderProvider)(trackId);
    return {
      for (final l in lines)
        if (l.words.isNotEmpty) l.startMs.toInt(): l.words,
    };
  } catch (_) {
    return const {};
  }
});

/// How many of [words] have started at [clockMs] (a `lyricsClock` time).
int wordsSung(List<LyricWord> words, int clockMs) {
  var n = 0;
  for (final w in words) {
    if (w.startMs.toInt() <= clockMs) n++;
  }
  return n;
}
