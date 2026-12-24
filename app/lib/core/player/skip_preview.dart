/// Next / previous show the new song at once.
///
/// The core answers a skip only after it has found the new song's stream (slow).
/// This file holds the pure parts of showing the target straight away: picking
/// the target, a small cache of song details, and the switch itself. It needs
/// neither media_kit nor the bridge (like `player_math.dart`), so tests run
/// with plain fakes. `serene_player.dart` only wires it.
library;

import 'dart:async';
import 'dart:collection';

import '../bridge/generated/models.dart' show Track;
import 'player_types.dart';

/// A seek counts as "restart the song" when more than this has played
/// (mirrors `RESTART_THRESHOLD_MS` in `core/crates/queue`).
const restartThreshold = Duration(seconds: 3);

/// What a skip will do, as far as the app can tell without the core.
enum SkipKind {
  /// Go to another song in the queue: show it now.
  switchTo,

  /// Same song back to 0:00.
  restart,

  /// The app can't tell (no next song, empty queue...): let the core decide.
  none,
}

class SkipPlan {
  const SkipPlan._(this.kind, this.index, this.trackId);
  const SkipPlan.none() : this._(SkipKind.none, null, null);
  const SkipPlan.restart() : this._(SkipKind.restart, null, null);
  const SkipPlan.to(int index, String trackId)
    : this._(SkipKind.switchTo, index, trackId);

  final SkipKind kind;

  /// Index in the queue's items of the target (switchTo only).
  final int? index;
  final String? trackId;

  @override
  String toString() => 'SkipPlan($kind, $index, $trackId)';
}

/// Next: the song after the current one. At the end of the queue only repeat
/// "all" wraps to the first song; otherwise the core decides (it may continue
/// with similar songs), so there is nothing to show yet.
SkipPlan planNext({
  required List<String> ids,
  required int index,
  required bool repeatAll,
}) {
  if (ids.isEmpty || index < 0 || index >= ids.length) return const SkipPlan.none();
  if (index + 1 < ids.length) return SkipPlan.to(index + 1, ids[index + 1]);
  if (repeatAll) return SkipPlan.to(0, ids.first);
  return const SkipPlan.none();
}

/// Previous: more than 3 s in (or at the first song) restarts the song,
/// otherwise the song before it.
SkipPlan planPrevious({
  required List<String> ids,
  required int index,
  required Duration position,
  bool repeatAll = false,
  bool shuffle = false,
}) {
  if (ids.isEmpty || index < 0 || index >= ids.length) return const SkipPlan.none();
  if (position > restartThreshold) return const SkipPlan.restart();
  if (index == 0) {
    if (!repeatAll || ids.length == 1) return const SkipPlan.restart();
    // Repeat all goes round: the last song (shuffled, only the core knows).
    return shuffle ? const SkipPlan.none() : SkipPlan.to(ids.length - 1, ids.last);
  }
  return SkipPlan.to(index - 1, ids[index - 1]);
}

/// Previous pressed again soon after it restarted the song means "go back a
/// song", however far the song has played since.
class PreviousPresses {
  static const Duration window = Duration(seconds: 5);
  String? _restartedId;
  DateTime? _at;

  /// The position to decide on for this press.
  Duration positionFor(String? trackId, Duration position, DateTime now) {
    final at = _at;
    final again = trackId != null && trackId == _restartedId && at != null && now.difference(at) <= window;
    _restartedId = !again && position > restartThreshold ? trackId : null;
    _at = now;
    return again ? Duration.zero : position;
  }
}

/// Jump to [target] (the Queue screen). Outside the queue the core decides.
/// Jumping to the song already showing is not a switch.
SkipPlan planSkipTo({required List<String> ids, required int target}) {
  if (target < 0 || target >= ids.length) return const SkipPlan.none();
  return SkipPlan.to(target, ids[target]);
}

/// The songs the player has seen lately (now playing, preloaded, updated),
/// so a skip can show the target's title and cover without asking anyone.
class TrackCache {
  TrackCache({this.max = 200});
  final int max;
  final LinkedHashMap<String, Track> _m = LinkedHashMap();

  int get length => _m.length;

  void put(Track t) {
    _m.remove(t.id);
    _m[t.id] = t;
    while (_m.length > max) {
      _m.remove(_m.keys.first);
    }
  }

  Track? get(String id) {
    final t = _m.remove(id);
    if (t != null) _m[id] = t; // most recently used goes last
    return t;
  }
}

/// The switch shown while the core works: the target song, 0:00, buffering,
/// no old error.
PlayerSnapshot switchedTo(PlayerSnapshot s, Track t) => s.copyWith(
  track: () => t,
  position: Duration.zero,
  duration: () => t.durationMs == null ? null : Duration(milliseconds: t.durationMs!),
  buffering: true,
  lastError: () => null,
);

/// [before] put back (the core call failed), keeping what changed meanwhile
/// that the switch didn't touch (the queue, sleep timer, volume).
PlayerSnapshot revertedTo(PlayerSnapshot now, PlayerSnapshot before) => now.copyWith(
  track: () => before.track,
  position: before.position,
  duration: () => before.duration,
  buffering: before.buffering,
  lastError: () => before.lastError,
);

typedef TrackLookup = Future<Track?> Function(String trackId);

/// Runs one skip: shows the target at once, silences the old song, calls the
/// core, and puts the old picture back if the core call throws.
class SkipPreview {
  SkipPreview({
    required this.read,
    required this.write,
    required this.lookup,
    required this.cache,
    required this.preloadedTrack,
    required this.silence,
    required this.seekToStart,
    required this.stopOld,
    this.safety = const Duration(seconds: 4),
  });

  final PlayerSnapshot Function() read;
  final void Function(PlayerSnapshot) write;

  /// Song details from the local database (slow-ish, may be null).
  final TrackLookup lookup;
  final TrackCache cache;

  /// The song loaded ahead for gapless play, if any.
  final Track? Function() preloadedTrack;

  /// Mute the old song's sound (true) or let it be heard again (false).
  final void Function(bool silenced) silence;

  /// Back to 0:00 in the song that is playing (restart).
  final Future<void> Function() seekToStart;

  /// Stop the old song for good (pause, tell the core nothing). Used when the
  /// core moved on to the target but never sent a song (waiting for the
  /// connection, a skipped song): the old sound must not come back.
  final Future<void> Function() stopOld;

  /// If the core call returned and no `NowPlaying` came within this long, the
  /// switch is dropped (nothing started) and the old picture comes back.
  final Duration safety;

  PlayerSnapshot? _before;
  bool _confirmed = false;
  bool _pausedDuringWait = false;

  String? _targetId;
  int? _targetIndex;
  int _gen = 0;
  Timer? _safetyTimer;

  /// A switch is shown and the core hasn't confirmed it yet. While true the
  /// old song's position, end and buffering events must be ignored.
  bool get pending => _before != null;
  String? get targetId => _targetId;
  int? get targetIndex => _targetIndex;

  /// The queue index to plan from: the song on screen, not the core's older
  /// answer (two quick presses of next move two songs).
  int effectiveIndex(int queueIndex) => _targetIndex ?? queueIndex;

  /// The core confirmed (`NowPlaying`) or stopped (queue ended): the switch is over.
  void settle() {
    if (_before == null) return;
    _clear();
    silence(false);
  }

  /// The person pressed pause while this skip waits: it wins over the core's
  /// autoplay. No effect when no skip is pending.
  void notePause() {
    if (_before != null) _pausedDuringWait = true;
  }

  /// The person pressed play while this skip waits: cancels [notePause].
  void notePlay() {
    if (_before != null) _pausedDuringWait = false;
  }

  /// Whether the song the core sends for this skip should start playing:
  /// the core's wish, unless the person paused during the wait.
  bool autoplayFor(bool coreAutoplay) => coreAutoplay && !_pausedDuringWait;

  /// The core's `NowPlaying` arrived: the switch stays until [settle].
  void confirm() {
    if (_before == null) return;
    _confirmed = true;
    _safetyTimer?.cancel();
    _safetyTimer = null;
  }

  void _clear() {
    _confirmed = false;
    _pausedDuringWait = false;
    _safetyTimer?.cancel();
    _safetyTimer = null;
    _before = null;
    _targetId = null;
    _targetIndex = null;
    _gen++;
  }

  /// The core's queue already points at [id].
  bool _coreMoved(String id) {
    final q = read().queue;
    if (q == null || q.index < 0 || q.index >= q.items.length) return false;
    return q.items[q.index].trackId == id;
  }

  /// The core moved on but sent no song: keep the new song shown, stop the old.
  void _keepTarget() {
    _clear();
    stopOld().whenComplete(() => silence(false));
  }

  /// The core says the song is changing to [t] (`TrackChanging`, sent right
  /// after the queue moves, before the stream is found).
  /// - Our own skip already shows [t]: nothing more.
  /// - Our skip showed another song (a repeat-all wrap guessed wrong): the
  ///   screen follows the core.
  /// - No skip pending (started elsewhere): it becomes a pending switch, the
  ///   old sound is muted. `NowPlaying` settles it as usual.
  void onCoreChanging(Track t) {
    cache.put(t);
    if (_before != null) {
      if (_targetId == t.id) return;
      _targetId = t.id;
      _targetIndex = null;
      write(switchedTo(read(), t));
      return;
    }
    _before = read();
    _targetId = t.id;
    _confirmed = false;
    final gen = ++_gen;
    silence(true);
    write(switchedTo(read(), t));
    // The core waits up to 10 s for a stream: give it longer than our own skips.
    _safetyTimer = Timer(safety + const Duration(seconds: 10), () {
      if (_gen != gen || _before == null || _confirmed) return;
      // The core moved the queue itself, so the new song stays; stop the old.
      _keepTarget();
    });
  }

  Track? _known(String id) {
    final p = preloadedTrack();
    if (p != null && p.id == id) return p;
    return cache.get(id);
  }

  /// Show [plan], then await [coreCall]. A throw from [coreCall] restores the
  /// old picture and is passed on.
  Future<void> run(SkipPlan plan, Future<void> Function() coreCall) async {
    switch (plan.kind) {
      case SkipKind.none:
        return coreCall();
      case SkipKind.restart:
        await seekToStart();
        return coreCall();
      case SkipKind.switchTo:
        break;
    }
    final id = plan.trackId!;
    // A second press while the first is pending keeps the oldest "before".
    final before = _before ?? read();
    _before = before;
    _targetId = id;
    _targetIndex = plan.index;
    _confirmed = false;
    _safetyTimer?.cancel();
    final gen = ++_gen;
    silence(true);

    final known = _known(id);
    if (known != null) {
      write(switchedTo(read(), known));
    } else {
      // No details yet: say "loading" now, show the song when they arrive.
      write(read().copyWith(buffering: true, lastError: () => null));
      unawaited(
        lookup(id).then<void>((t) {
          if (t == null) return;
          cache.put(t);
          if (_gen != gen || _before == null || _targetId != id) return;
          write(switchedTo(read(), t));
        }).catchError((Object _) {}),
      );
    }

    try {
      await coreCall();
    } catch (_) {
      if (_gen == gen && _before != null) {
        if (_coreMoved(_targetId ?? id)) {
          _keepTarget();
        } else {
          write(revertedTo(read(), _before!));
          _clear();
          silence(false);
        }
      }
      rethrow;
    }
    // The core is done. Its NowPlaying normally arrives about now and settles
    // the switch; if it never does, undo after the safety time.
    if (_gen == gen && _before != null && !_confirmed) {
      _safetyTimer = Timer(safety, () {
        if (_gen != gen || _before == null || _confirmed) return;
        if (_coreMoved(_targetId ?? id)) {
          _keepTarget();
          return;
        }
        final was = _before!;
        final shown = read().track?.id;
        if (shown == (_targetId ?? id)) write(revertedTo(read(), was));
        _clear();
        silence(false);
      });
    }
  }
}
