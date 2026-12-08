/// Keeps the import progress bar honest: songs done / total, never going
/// backwards, with the total fixed once it is known.
library;

/// Feeds on the core's progress events and gives the bar a target fraction and
/// how long to take getting there (the gap between the last two events).
class ImportProgressTracker {
  ImportProgressTracker({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;
  final DateTime Function() _clock;

  int _done = 0;
  int _total = 0;
  double _target = 0;
  DateTime? _lastEvent;
  Duration _interval = const Duration(milliseconds: 800);

  /// Slowest and fastest the bar will glide between two updates.
  static const minInterval = Duration(milliseconds: 250);
  static const maxInterval = Duration(milliseconds: 2500);

  int get done => _done;

  /// 0 until the total is known.
  int get total => _total;
  bool get known => _total > 0;

  /// Where the bar should be heading, 0..1. Null until the total is known.
  double? get target => known ? _target : null;

  /// How long to take over the next glide.
  Duration get interval => _interval;

  /// Takes one progress event. Done only ever goes up. The total is the largest
  /// seen (the core fixes it before the first event, but if it ever grew, the bar
  /// would still not move backwards: the target is the larger of the old target
  /// and done / total).
  void update(int done, int total) {
    if (total > _total) _total = total;
    if (done > _done) _done = done;
    if (_total > 0) {
      if (_done > _total) _done = _total;
      final f = (_done / _total).clamp(0.0, 1.0);
      if (f > _target) _target = f;
    }
    final now = _clock();
    final last = _lastEvent;
    if (last != null) {
      final gap = now.difference(last);
      // Smooth the estimate so one slow song does not make the bar lurch.
      final ms = (_interval.inMilliseconds * 0.5 + gap.inMilliseconds * 0.5).round();
      _interval = Duration(milliseconds: ms.clamp(minInterval.inMilliseconds, maxInterval.inMilliseconds));
    }
    _lastEvent = now;
  }
}
