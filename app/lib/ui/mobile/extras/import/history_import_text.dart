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
    'Saved ${sereneCount(r.playsSaved, 'play')}.',
    if (r.songsToLink > 0) 'Finding ${sereneCount(r.songsToLink, 'song')} in the background.',
    ...notes,
  ].join(' ');
}

/// How the background linking is going; null when there is nothing to say.
String? historyProgressText(b.HistoryImportProgress p) {
  if (p.songsWaiting > 0) {
    final added = p.playsAdded > 0 ? ' ${sereneCount(p.playsAdded, 'play')} added so far.' : '';
    final paused = p.running ? '' : ' Paused; it carries on next time the app opens.';
    return 'Finding your songs: ${sereneCount(p.songsWaiting, 'song')} left.$added$paused';
  }
  if (p.songsLinked == 0) {
    return p.songsNotFound == 0 ? null : '${sereneCount(p.songsNotFound, 'song')} from your history could not be found.';
  }
  final notFound = p.songsNotFound > 0 ? ' ${sereneCount(p.songsNotFound, 'song')} could not be found.' : '';
  return 'All done: ${sereneCount(p.playsAdded, 'play')} added to your history.$notFound';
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
