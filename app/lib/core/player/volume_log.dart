/// Every change of Serene's own loudness, in the log: from what, to what, why
/// and where in the song. So "the sound goes up and down" is seen to be Serene
/// or not.
library;

import 'dart:async';
import 'dart:math' as math;

class VolumeLog {
  VolumeLog(this.log);

  final void Function(String line) log;

  /// A fade is many small steps: one line once it stands still this long.
  static const _still = Duration(milliseconds: 400);

  /// A long fade (sleep timer) says how far it is this often.
  static const _atLeast = Duration(seconds: 10);

  double? _from;
  late double _now;
  double _low = 0, _high = 0;
  Map<String, double> _was = const {};
  final _why = <String>{};
  int _at = 0;
  Timer? _timer, _long;

  /// [volume] is what the player is set to (0..1) at [seconds] into the song.
  /// [parts]: everything it is made of; the ones that change are the reason.
  void note(double volume, Map<String, double> parts, int seconds) {
    final first = _was.isEmpty;
    final changed = [for (final p in parts.entries) if (_was[p.key] != p.value) p.key];
    _was = parts;
    if (first) {
      _now = volume;
      log('[volume] starts at ${text(volume)}');
      return;
    }
    if (volume == _now) return;
    if (_from == null) {
      _from = _low = _high = _now;
      _at = seconds;
      _long = Timer(_atLeast, _say);
    }
    _why.addAll(changed);
    _now = volume;
    _low = math.min(_low, volume);
    _high = math.max(_high, volume);
    _timer?.cancel();
    _timer = Timer(_still, _say);
  }

  void _say() {
    dispose();
    final from = _from;
    if (from == null) return;
    _from = null;
    final why = _why.join(' + ');
    _why.clear();
    // Down and up again (a pause) ends where it began.
    final between = [
      if (_low < math.min(from, _now)) 'down to ${text(_low)} in between',
      if (_high > math.max(from, _now)) 'up to ${text(_high)} in between',
    ];
    if (from == _now && between.isEmpty) return;
    log('[volume] ${text(from)} → ${text(_now)}${between.isEmpty ? '' : ' (${between.join(', ')})'} at $_at s, because of: $why');
  }

  void dispose() {
    _timer?.cancel();
    _long?.cancel();
  }

  /// The player's scale is cubic, so the decibels say how much is really heard.
  static String text(double v) =>
      v <= 0 ? 'silent' : '${(v * 100).round()}% (${(60 * math.log(v) / math.ln10).toStringAsFixed(1)} dB)';
}
