/// "DJ mix": the end of a song blends into the start of the next one.
///
/// The player keeps playing exactly as without it (one gapless playlist, and
/// the core hears about the end of a song from it, once). A second, short-lived
/// player ("deck") plays the start of the next song on top while the old one
/// fades out. When the main player has moved on to that song by itself it is
/// moved, muted, to where the deck is; then the deck fades into it and is gone.
/// Anything unexpected drops the deck and leaves the plain gapless change.
library;

import 'dart:async';
import 'dart:math' as math;

const minSongForMix = Duration(seconds: 60);

/// Biggest change of speed used to match two songs' tempo.
const maxTempoChange = 0.06;

class MixPlan {
  const MixPlan({required this.startAt, required this.length, required this.rate});

  /// Position in the old song where the blend begins.
  final Duration startAt;
  final Duration length;

  /// Speed of the new song at first (1.0 = as it is).
  final double rate;
}

/// The plan for this pair of songs, or null: then nothing at all is done.
MixPlan? planMix({
  required int seconds,
  required String? currentId,
  required String? nextId,
  required Duration? duration,
  required Duration? nextDuration,
  required bool repeatOne,
  required bool stopsAfterThis,
  double? bpm,
  double? nextBpm,
}) {
  if (seconds <= 0 || currentId == null || nextId == null || currentId == nextId) return null;
  if (repeatOne || stopsAfterThis) return null;
  if (duration == null || duration < minSongForMix) return null;
  if (nextDuration == null || nextDuration < minSongForMix) return null;
  final length = Duration(seconds: seconds.clamp(4, 12));
  return MixPlan(startAt: duration - length, length: length, rate: tempoRate(bpm, nextBpm));
}

/// How fast to play a song of [nextBpm] so its beat matches [bpm]; 1.0 when a
/// tempo is unknown or they are too far apart. 60 and 120 count as the same.
double tempoRate(double? bpm, double? nextBpm) {
  if (bpm == null || nextBpm == null || bpm <= 0 || nextBpm <= 0) return 1;
  for (final r in [bpm / nextBpm, 2 * bpm / nextBpm, bpm / (2 * nextBpm)]) {
    if (r.isFinite && (r - 1).abs() <= maxTempoChange) return r;
  }
  return 1;
}

/// Volumes at [t] (0 to 1) of the blend. The two keep the same loudness together.
({double out, double into}) mixVolumes(double t) {
  final x = t.clamp(0.0, 1.0);
  if (x == 0) return (out: 1, into: 0);
  if (x == 1) return (out: 0, into: 1);
  return (out: math.cos(x * math.pi / 2), into: math.sin(x * math.pi / 2));
}

/// [rate] going back to 1.0 as [t] goes from 0 to 1.
double easedRate(double rate, double t) => rate + (1 - rate) * t.clamp(0.0, 1.0);

/// The second player.
abstract class MixDeck {
  /// Loads the song silent and paused at its start.
  Future<void> prepare();
  Future<void> play();
  Future<void> setVolume(double v);
  Future<void> setRate(double r);
  Duration get position;
  Future<void> dispose();
}

/// What the mixer needs from the main player.
abstract class MixHost {
  Duration get position;
  bool get buffering;

  /// The main player's part of the blend (1 = as normal).
  void setMixFade(double f);

  /// How loud the next song should be on the deck at full.
  double get deckVolume;

  /// Moves the main player without telling the core about a seek.
  Future<void> moveTo(Duration position);
}

enum _Step { idle, loading, blending, waiting, joining, crossing }

class DjMixer {
  DjMixer({required this.host, required this.newDeck, required this.log, this.tick = const Duration(milliseconds: 50)});

  final MixHost host;

  /// A deck for the song that is preloaded now, or null when there is none.
  final MixDeck? Function() newDeck;
  final void Function(String line) log;
  final Duration tick;

  static const _loadAhead = Duration(seconds: 5);
  static const _easeFor = Duration(seconds: 2);
  static const _crossFor = Duration(milliseconds: 250);

  /// The main player never got to the next song, or never caught up: give up.
  static const _waitAtMost = Duration(seconds: 15);
  static const _closeEnough = Duration(milliseconds: 40);

  _Step _step = _Step.idle;
  MixPlan? _plan;
  MixDeck? _deck;
  Timer? _timer;
  Duration _inStep = Duration.zero;
  int _run = 0;
  bool _ready = false;
  bool _easing = false;
  bool _busy = false;

  /// It failed for this pair of songs: don't try again on every position.
  bool _broken = false;
  int _moves = 0;
  Duration _lead = const Duration(milliseconds: 200);

  bool get active => _step != _Step.idle;

  /// Has the main player moved on to the song the deck plays?
  bool get advanced => _step == _Step.joining || _step == _Step.crossing;

  /// Feed every position of the old song, with the plan for this pair (or null).
  void onPosition(Duration p, MixPlan? plan) {
    if (_step == _Step.idle) {
      if (plan == null || p < plan.startAt - _loadAhead || p >= plan.startAt) {
        _broken = false;
        return;
      }
      if (_broken) return;
      unawaited(_load(plan));
    } else if (_step == _Step.loading) {
      if (plan == null) return abort('something changed');
      if (p < _plan!.startAt) return;
      if (!_ready) return abort('the next song was not ready in time');
      unawaited(_begin());
    }
  }

  Future<void> _load(MixPlan plan) async {
    final run = ++_run;
    _step = _Step.loading;
    _plan = plan;
    _ready = false;
    try {
      final d = _deck = newDeck();
      if (d == null) {
        _broken = true;
        return abort('no next song');
      }
      await d.setVolume(0);
      await d.prepare();
      if (run != _run) return;
      if (plan.rate != 1) await d.setRate(plan.rate);
      if (run == _run) _ready = true;
    } catch (e) {
      if (run != _run) return;
      _broken = true;
      abort('${e.runtimeType}');
    }
  }

  Future<void> _begin() async {
    final run = _run;
    _to(_Step.blending);
    log('[dj] blending over ${_plan!.length.inSeconds} s, speed ${_plan!.rate.toStringAsFixed(3)}');
    try {
      await _deck!.play();
    } catch (e) {
      if (run == _run) abort('${e.runtimeType}');
      return;
    }
    if (run == _run) _timer = Timer.periodic(tick, (_) => unawaited(_tick(run)));
  }

  void _to(_Step s) {
    _step = s;
    _inStep = Duration.zero;
  }

  Future<void> _tick(int run) async {
    if (run != _run) return;
    _inStep += tick;
    if (_busy) return; // a move is still under way
    _busy = true;
    try {
      await _work(run);
    } catch (e) {
      if (run == _run) abort('${e.runtimeType}');
    } finally {
      _busy = false;
    }
  }

  Future<void> _work(int run) async {
    final d = _deck!;
    switch (_step) {
      case _Step.idle || _Step.loading:
        return;
      case _Step.blending:
        final t = _inStep.inMicroseconds / _plan!.length.inMicroseconds;
        final v = mixVolumes(t);
        host.setMixFade(v.out);
        await d.setVolume(v.into * host.deckVolume);
        if (run == _run && t >= 1 && _step == _Step.blending) _to(_Step.waiting);
      case _Step.waiting:
        await d.setVolume(host.deckVolume);
        if (run == _run && _inStep > _waitAtMost) abort('the song did not end');
      case _Step.joining:
        await d.setVolume(host.deckVolume);
        if (run != _run) return;
        if (_easing) {
          final t = _inStep.inMicroseconds / _easeFor.inMicroseconds;
          await d.setRate(easedRate(_plan!.rate, t));
          if (t < 1) return;
          _easing = false;
          _inStep = Duration.zero;
          return;
        }
        if (_inStep > _waitAtMost || _moves > 8) return abort('the player did not catch up');
        if (_moves > 0) {
          if (host.buffering || _inStep < const Duration(milliseconds: 300)) return;
          final behind = d.position - host.position;
          if (behind.abs() <= _closeEnough || (_moves >= 4 && behind.abs() < const Duration(milliseconds: 400))) {
            _to(_Step.crossing);
            return;
          }
          // Each phone takes its own time to move: aim better next time.
          _lead = Duration(milliseconds: (_lead + behind).inMilliseconds.clamp(0, 3000));
        }
        _moves++;
        _inStep = Duration.zero;
        await host.moveTo(d.position + _lead);
      case _Step.crossing:
        final t = (_inStep.inMicroseconds / _crossFor.inMicroseconds).clamp(0.0, 1.0);
        host.setMixFade(t);
        await d.setVolume((1 - t) * host.deckVolume);
        if (run == _run && t >= 1) {
          log('[dj] blended');
          _end();
        }
    }
  }

  /// The main player went on to the next song by itself.
  void onAdvanced() {
    if (_step == _Step.idle) return;
    if (_step == _Step.loading) return abort('the song ended early');
    // From here the main player is the new song from its start: silent until it
    // has caught up with the deck.
    host.setMixFade(0);
    _moves = 0;
    _easing = _plan!.rate != 1;
    _to(_Step.joining);
  }

  /// Another song was preloaded: only matters while the deck's song is still to
  /// come (after the change it is simply the song after this one).
  void onNextChanged() {
    if (!advanced) abort('the next song changed');
  }

  /// Back to the plain player at once. [keepPlace]: when the main player is on
  /// the new song already, move it to where the listener is in it (not when the
  /// person chose another place or song).
  void abort(String why, {bool keepPlace = true}) {
    if (_step == _Step.idle) return;
    log('[dj] no blend: $why');
    final to = _step == _Step.joining ? _deck?.position : null;
    if (keepPlace && to != null && (to - host.position).abs() > const Duration(seconds: 1)) {
      unawaited(host.moveTo(to).catchError((Object _) {}));
    }
    _end();
  }

  void _end() {
    _run++;
    _timer?.cancel();
    _timer = null;
    _step = _Step.idle;
    _plan = null;
    _ready = false;
    _lead = const Duration(milliseconds: 200);
    final d = _deck;
    _deck = null;
    host.setMixFade(1);
    if (d != null) unawaited(d.dispose().catchError((Object _) {}));
  }
}
