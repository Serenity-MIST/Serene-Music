/// Which songs are queued, downloading or just finished, from the core's live download
/// events, so a song row can draw the queued / progress / done mark as it happens. Songs
/// finished before this page opened come from [downloadedIdsProvider]. Tests override
/// [downloadEventsProvider].
library;

import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as b;
import '../../../design/design.dart' show SereneDownloadStatus;
import 'providers.dart';

/// A song that is waiting, downloading or done ([progress] is 0 to 1).
typedef DownloadActivity = ({SereneDownloadStatus status, double progress});

/// The core's live download events. Replaced in tests with a fake stream.
final downloadEventsProvider = Provider<Stream<b.DownloadEvent> Function()>((ref) => b.downloadEvents);

final downloadActivityProvider = StreamProvider<Map<String, DownloadActivity>>((ref) async* {
  final now = <String, DownloadActivity>{};
  // The saved-songs lists and counts catch up once after a burst of finished downloads, not
  // once per song: each recount reads Core again (R3).
  Timer? catchUp;
  ref.onDispose(() => catchUp?.cancel());
  void catchUpSoon() {
    catchUp?.cancel();
    catchUp = Timer(const Duration(seconds: 2), () {
      ref.invalidate(downloadedIdsProvider);
      ref.invalidate(downloadedTracksProvider);
      ref.invalidate(downloadCountsProvider);
    });
  }

  try {
    await for (final e in ref.watch(downloadEventsProvider)()) {
      final id = e.trackId;
      if (id == null) continue;
      switch (e.kind) {
        case b.DownloadEventKind.queued || b.DownloadEventKind.waiting:
          now[id] = (status: SereneDownloadStatus.queued, progress: 0);
        case b.DownloadEventKind.progress:
          final total = e.bytesTotal?.toInt() ?? 0;
          final done = e.bytesDone?.toInt() ?? 0;
          now[id] = (status: SereneDownloadStatus.downloading, progress: total > 0 ? (done / total).clamp(0.0, 1.0) : 0);
        case b.DownloadEventKind.done:
          // Shown as done at once; the saved-songs lists catch up from the core.
          now[id] = (status: SereneDownloadStatus.done, progress: 1);
          catchUpSoon();
        case b.DownloadEventKind.failed || b.DownloadEventKind.removed:
          now.remove(id);
        case b.DownloadEventKind.storage:
          continue;
      }
      yield Map.unmodifiable(now);
    }
  } catch (_) {
    // No core (tests, start-up): no live marks.
  }
});

/// What a song row draws for its download: done when it is saved, else what the live events
/// say (queued, downloading with progress, done just now), else nothing.
DownloadActivity downloadMarkFor(WidgetRef ref, String trackId, bool saved) {
  final live = ref.watch(downloadActivityProvider.select((v) => v.value?[trackId]));
  if (saved) return (status: SereneDownloadStatus.done, progress: 1);
  return live ?? (status: SereneDownloadStatus.none, progress: 0);
}
