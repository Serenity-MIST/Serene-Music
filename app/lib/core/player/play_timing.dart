/// Where the time goes between the core saying "play this" and sound.
/// Pure (a clock is passed in), so tests need no player.
library;

/// The first sound is the first position that moved this far past where the
/// song was opened. (The 500 ms rule in the player is for recovery, not for
/// measuring: it counted half a second of audio that had already been heard.)
const firstSoundAdvance = Duration(milliseconds: 50);

class PlayTimeline {
  PlayTimeline({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  DateTime? _event;
  DateTime? _handled;
  DateTime? _openStart;
  DateTime? _openDone;
  DateTime? _firstSound;
  bool _armed = false;
  bool _open = false;

  /// A `NowPlaying` is being handled. [received] is when the event arrived
  /// (before it waited in the event chain); null = now.
  void begin({DateTime? received}) {
    final t = _now();
    _event = received ?? t;
    _handled = t;
    _openStart = null;
    _openDone = null;
    _firstSound = null;
    _armed = false;
    _open = true;
  }

  void openStart() => _openStart = _now();

  void openDone() => _openDone = _now();

  /// Start watching for the first sound (the song is playing or was just
  /// started).
  void arm() => _armed = true;

  /// Feed every position. Returns true once, at the first position more than
  /// [firstSoundAdvance] past [from] after [arm].
  bool onPosition(Duration p, Duration from) {
    if (!_armed || p <= from + firstSoundAdvance) return false;
    _armed = false;
    _firstSound = _now();
    return true;
  }

  /// Milliseconds from the open finishing to the first sound, or null.
  int? get openToSoundMs {
    final d = _openDone, f = _firstSound;
    return d == null || f == null ? null : f.difference(d).inMilliseconds;
  }

  /// Milliseconds from the core's event to the first sound, or null.
  int? get eventToSoundMs {
    final e = _event, f = _firstSound;
    return e == null || f == null ? null : f.difference(e).inMilliseconds;
  }

  /// One line for the log, or null when no song open is being measured. The
  /// marks are relative to the moment the core's event arrived. Printing
  /// ends the measurement.
  String? line({int? tapMs, bool? prepared}) {
    final e = _event;
    if (!_open || e == null) return null;
    _open = false;
    String at(DateTime? t) => t == null ? '-' : '+${t.difference(e).inMilliseconds} ms';
    final tap = tapMs == null
        ? ''
        : ', tap to sound $tapMs ms (prepared early: ${prepared == true ? 'yes' : 'no'})';
    return '[player] timing: event +0 ms, handled ${at(_handled)}, '
        'open start ${at(_openStart)}, open done ${at(_openDone)}, '
        'first sound ${at(_firstSound)}$tap';
  }
}
