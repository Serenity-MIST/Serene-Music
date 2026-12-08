/// Which songs are queued or downloading right now, from the core's live download
/// events, so a song row can draw the queued / progress mark. Finished songs come
/// from [downloadedIdsProvider]. Tests override this.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as b;
import '../../../design/design.dart' show SereneDownloadStatus;

/// A song that is waiting or downloading ([progress] is 0 to 1).
typedef DownloadActivity = ({SereneDownloadStatus status, double progress});

final downloadActivityProvider = StreamProvider<Map<String, DownloadActivity>>((ref) async* {
  final now = <String, DownloadActivity>{};
  try {
    await for (final e in b.downloadEvents()) {
      final id = e.trackId;
      if (id == null) continue;
      switch (e.kind) {
        case b.DownloadEventKind.queued || b.DownloadEventKind.waiting:
          now[id] = (status: SereneDownloadStatus.queued, progress: 0);
        case b.DownloadEventKind.progress:
          final total = e.bytesTotal?.toInt() ?? 0;
          final done = e.bytesDone?.toInt() ?? 0;
          now[id] = (status: SereneDownloadStatus.downloading, progress: total > 0 ? (done / total).clamp(0.0, 1.0) : 0);
        case b.DownloadEventKind.done || b.DownloadEventKind.failed || b.DownloadEventKind.removed:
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
