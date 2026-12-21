/// Plain words for a listening-history import: what the fast step saved, and how
/// the background linking is going. Used by Settings > History and Extras > Import.
library;

import 'dart:async';

import '../../../../core/bridge/bridge.dart' as b;
import '../../../../design/design.dart' show sereneCount;

/// What the fast step did, in a sentence or two.
String historyStartText(b.HistoryImportStart r) {
  final notes = [
    if (r.duplicates > 0) '${sereneCount(r.duplicates, 'play')} logged twice counted once.',
    if (r.tooShort > 0) '${sereneCount(r.tooShort, 'play')} under 30 seconds left out.',
    if (r.filesFailed > 0) '${sereneCount(r.filesFailed, 'file')} could not be read.',
  ];
  if (r.playsSaved == 0) {
    return ['Nothing new to add. These plays were already in your history.', ...notes].join(' ');
  }
  return [
    'Added ${sereneCount(r.playsSaved, 'play')} to your history and stats.',
    if (r.songsToLink > 0) 'Finding ${sereneCount(r.songsToLink, 'new song')} in the background.',
    ...notes,
  ].join(' ');
}

/// How the background finding is going, in one line (each file is on the progress page);
/// null when there is nothing to say.
String? historyProgressText(b.HistoryImportProgress p) {
  if (p.files.isEmpty && p.songsWaiting == 0) return null;
  final files = sereneCount(p.files.length, 'file');
  if (p.songsWaiting == 0) return 'All songs checked in $files.';
  final paused = p.running ? '' : ' Paused; it carries on next time the app opens.';
  return 'Finding your songs: ${sereneCount(p.songsWaiting, 'song')} left in $files.$paused';
}

/// Asks the core every second while something listens; the timer stops when nothing does.
Stream<b.HistoryImportProgress> pollHistoryImport(Future<b.HistoryImportProgress> Function() read) {
  late final StreamController<b.HistoryImportProgress> c;
  Timer? timer;
  Future<void> tick() async {
    try {
      final p = await read();
      if (!c.isClosed) c.add(p);
    } catch (_) {
      // The core isn't ready yet; try again next second.
    }
  }

  c = StreamController<b.HistoryImportProgress>(
    onListen: () {
      tick();
      timer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
    },
    onCancel: () {
      timer?.cancel();
      return c.close();
    },
  );
  return c.stream;
}
