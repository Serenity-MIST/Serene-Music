/// "Getting your library, 60%": shown on a new device while a large library is
/// still coming in. The app can be used meanwhile.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'you_backend.dart';

/// The line to show after [e]; [now] is the one on screen (null = none).
String? arrivingLine(String? now, api.SyncEvent e) {
  final label = e.label, fraction = e.fraction;
  // Backups send progress too, with other words.
  if (e.kind == api.SyncEventKind.progress && label != null && fraction != null && label.startsWith('Getting your ')) {
    return fraction >= 1 ? null : '$label, ${(fraction * 100).floor()}%';
  }
  final stopped = switch (e.status?.phase) {
    null || api.SyncPhase.syncing => e.kind == api.SyncEventKind.signedOut,
    _ => true,
  };
  return stopped ? null : now;
}

final libraryArrivingProvider = StreamProvider<String?>((ref) async* {
  String? line;
  try {
    await for (final e in ref.watch(youBackendProvider).syncEvents()) {
      final next = arrivingLine(line, e);
      if (next != line) yield line = next;
    }
  } catch (_) {
    // No live events (tests without the core): no line.
  }
});

class LibraryArrivingLine extends ConsumerWidget {
  const LibraryArrivingLine({super.key, this.padding = EdgeInsets.zero});
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final line = ref.watch(libraryArrivingProvider).value;
    if (line == null) return const SizedBox.shrink();
    return Padding(
      padding: padding,
      child: Text(line, key: const Key('libraryArriving'), style: SereneType.meta),
    );
  }
}
