import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/desktop/taskbar_progress.dart';

api.DownloadEvent _e(api.DownloadEventKind k, String id, [int? done, int? total]) => api.DownloadEvent(kind: k, trackId: id, bytesDone: done, bytesTotal: total);

void main() {
  test('the bar follows the batch and goes when it is done', () async {
    final events = StreamController<api.DownloadEvent>();
    final shown = <double>[];
    watchTaskbarProgress(events.stream, shown.add);
    Future<void> send(api.DownloadEvent e) async {
      events.add(e);
      await pumpEventQueue();
    }

    await send(_e(api.DownloadEventKind.queued, 'a'));
    await send(_e(api.DownloadEventKind.queued, 'b'));
    expect(shown, isEmpty, reason: 'only waiting');
    await send(_e(api.DownloadEventKind.progress, 'a', 50, 100));
    await send(_e(api.DownloadEventKind.progress, 'a', 100, 100));
    await send(_e(api.DownloadEventKind.done, 'a'));
    await send(_e(api.DownloadEventKind.progress, 'b', 50, 100));
    await send(_e(api.DownloadEventKind.done, 'b'));
    expect(shown, [0.25, 0.5, -1, 0.75, -1]);
    shown.clear();
    await send(_e(api.DownloadEventKind.done, 'saved while it played'));
    expect(shown, isEmpty);
  });

  test('a download that goes quiet takes the bar away', () async {
    final events = StreamController<api.DownloadEvent>();
    final shown = <double>[];
    watchTaskbarProgress(events.stream, shown.add, quiet: const Duration(milliseconds: 20));
    events.add(_e(api.DownloadEventKind.progress, 'a', 10, 100));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(shown, [0.1, -1]);
  });
}
