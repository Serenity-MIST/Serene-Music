/// The core's "moments" calls the player uses (good starts, scores, song
/// sound, the DJ's line). Every one treats a failure as "nothing": the music
/// must never stop or wait because of them. Faked in tests.
library;

import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show SongSound;

class MomentsCalls {
  const MomentsCalls();

  static Future<T?> _quiet<T>(Future<T?> Function() f) async {
    try {
      return await f();
    } catch (_) {
      return null;
    }
  }

  /// Where the song should start, or null for 0:00.
  Future<Duration?> goodPartStart(String trackId) => _quiet(() async {
    final ms = await api.goodPartStart(trackId: trackId);
    return ms == null || ms <= 0 ? null : Duration(milliseconds: ms);
  });
  Future<void> noteSeek(String trackId, Duration from, Duration to) =>
      _quiet<void>(() => api.noteSeek(trackId: trackId, fromMs: from.inMilliseconds, toMs: to.inMilliseconds));
  Future<void> noteSongStart(int ms) => _quiet<void>(() => api.noteSongStart(ms: ms));
  Future<void> noteMusicStop(String why) => _quiet<void>(() => api.noteMusicStop(why: why));
  Future<SongSound?> songSound(String trackId) => _quiet(() => api.songSound(trackId: trackId));
  Future<String?> djLine(String? currentId, String nextId) => _quiet(() => api.djLine(currentId: currentId, nextId: nextId));
}
