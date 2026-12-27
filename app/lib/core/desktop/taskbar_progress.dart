/// How far the songs being downloaded are, on Serene's picture on the taskbar.
library;

import 'dart:async';

import '../bridge/bridge.dart' as api;

/// Counts one batch: from the first song that comes down to the last.
class DownloadBatch {
  /// Songs still to come, each 0 to 1. Null: waiting its turn.
  final _open = <String, double?>{};
  int _finished = 0;

  /// 0 to 1, or null while nothing is coming down.
  double? get progress {
    if (!_open.values.any((v) => v != null)) return null;
    final sum = _open.values.fold<double>(0, (a, v) => a + (v ?? 0));
    return ((_finished + sum) / (_finished + _open.length)).clamp(0.0, 1.0);
  }

  void add(api.DownloadEvent e) {
    final id = e.trackId;
    if (id == null) return;
    switch (e.kind) {
      case api.DownloadEventKind.queued || api.DownloadEventKind.waiting:
        _open[id] = null;
      case api.DownloadEventKind.progress:
        final total = e.bytesTotal?.toInt() ?? 0, done = e.bytesDone?.toInt() ?? 0;
        _open[id] = total > 0 ? (done / total).clamp(0.0, 1.0) : 0;
      case api.DownloadEventKind.done:
        // A song that was saved while it played was never part of the batch.
        if (_open.containsKey(id)) _finished++;
        _open.remove(id);
      case api.DownloadEventKind.failed || api.DownloadEventKind.removed:
        _open.remove(id);
      case api.DownloadEventKind.storage:
        break;
    }
    if (_open.isEmpty) _finished = 0;
  }
}

/// Calls [show] when the bar should change: 0 to 1, or -1 for no bar. A song that
/// stops coming (paused, no connection) sends nothing more, so the bar goes after [quiet].
StreamSubscription<api.DownloadEvent> watchTaskbarProgress(
  Stream<api.DownloadEvent> events,
  void Function(double) show, {
  Duration quiet = const Duration(seconds: 30),
}) {
  final batch = DownloadBatch();
  var said = -1.0;
  Timer? gone;
  void say(double v) {
    if (v == said) return;
    said = v;
    show(v);
  }

  return events.listen((e) {
    batch.add(e);
    final p = batch.progress;
    // Whole percents: the bar can't show less.
    say(p == null ? -1 : (p * 100).round() / 100);
    gone?.cancel();
    if (p != null) gone = Timer(quiet, () => say(-1));
  }, onError: (Object _) {});
}
