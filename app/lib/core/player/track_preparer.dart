/// Tap a song and it starts fast: when a finger touches a song row the app asks
/// the core to get that song's stream ready (resolve and cache it, queue
/// untouched), about 100 to 200 ms before the tap is finished.
///
/// Also measures tap to sound, log-only: the touch time is noted per song and
/// the player logs the gap when that song's first sound arrives.
library;

import 'dart:async';

import '../bridge/bridge.dart' as core show prepareTrack;
import '../device/device_links.dart' show appLog;
import 'log_safe.dart';

/// Asks the core to get [trackId] ready (the bridge's `prepareTrack`).
typedef PrepareCall = Future<void> Function(String trackId);

/// The real call: the core resolves and caches the stream, queue untouched.
Future<void> prepareFromCore(String trackId) => core.prepareTrack(trackId: trackId);

/// When a finger touched each song, and whether it was prepared early.
class TapClock {
  TapClock({DateTime Function()? now, this.keepFor = const Duration(seconds: 15)})
    : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  /// A touch that didn't lead to a song starting is forgotten after this.
  final Duration keepFor;

  final Map<String, ({DateTime at, bool prepared})> _taps = {};

  void note(String trackId, {required bool prepared}) {
    final old = _taps[trackId];
    final stillFresh = old != null && _now().difference(old.at) < keepFor;
    // A second touch of the same row keeps the earlier time (the first touch
    // is when the person started waiting) and an earlier "prepared".
    _taps[trackId] = (
      at: stillFresh ? old.at : _now(),
      prepared: prepared || (stillFresh && old.prepared),
    );
  }

  /// The song's first sound arrived: returns the gap since its touch (once),
  /// or null if it wasn't started by a touch we saw.
  ({int ms, bool prepared})? sound(String trackId) {
    final t = _taps.remove(trackId);
    if (t == null) return null;
    final gap = _now().difference(t.at);
    if (gap > keepFor) return null;
    return (ms: gap.inMilliseconds, prepared: t.prepared);
  }

  /// The log line for [sound]'s result.
  static String line(({int ms, bool prepared}) r) =>
      '[player] tap to sound ${r.ms} ms (prepared early: ${r.prepared ? 'yes' : 'no'})';
}

class TrackPreparer {
  TrackPreparer({
    PrepareCall? call,
    required this.currentId,
    required this.preloadedId,
    DateTime Function()? now,
    void Function(String line)? log,
    this.repeatWindow = const Duration(seconds: 30),
  }) : _call = call ?? prepareFromCore,
       _now = now ?? DateTime.now,
       _log = log ?? appLog {
    taps = TapClock(now: _now);
  }

  final PrepareCall _call;
  final String? Function() currentId;
  final String? Function() preloadedId;
  final DateTime Function() _now;
  final void Function(String line) _log;

  /// The same song isn't prepared again within this long.
  final Duration repeatWindow;

  late final TapClock taps;

  final Map<String, DateTime> _done = {};
  String? _inFlight;
  String? _waiting;

  bool _recent(String id) {
    final at = _done[id];
    return at != null && _now().difference(at) < repeatWindow;
  }

  /// A finger touched the row of [trackId]: note the time and prepare it.
  void touch(String trackId) {
    final early = prepare(trackId);
    taps.note(trackId, prepared: early);
  }

  /// Gets [trackId] ready. Returns true when it is (or will be) ready ahead of
  /// the tap: asked now, asked within the last 30 s, or already preloaded.
  /// Skips the song playing now and the preloaded one; at most one call runs
  /// at a time and the latest request wins; errors are only logged.
  bool prepare(String trackId) {
    if (trackId == currentId()) return false;
    if (trackId == preloadedId()) return true;
    if (_recent(trackId) || trackId == _inFlight || trackId == _waiting) {
      return true;
    }
    if (_inFlight != null) {
      _waiting = trackId; // replaces an older waiting request
      return true;
    }
    unawaited(_start(trackId));
    return true;
  }

  Future<void> _start(String trackId) async {
    _inFlight = trackId;
    _done[trackId] = _now();
    try {
      await _call(trackId);
    } catch (e) {
      _log('[prepare] $trackId failed: ${logSafe('$e')}');
      _done.remove(trackId); // a failed one may be tried again
    } finally {
      _inFlight = null;
      final next = _waiting;
      _waiting = null;
      if (next != null && next != currentId() && next != preloadedId() && !_recent(next)) {
        unawaited(_start(next));
      }
    }
  }
}
