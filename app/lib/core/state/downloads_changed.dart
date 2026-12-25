/// Keeps counts, lists and storage numbers in step with downloads.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/bridge.dart' as b;

/// The core's live download events. Replaced in tests with a fake stream.
final downloadEventsProvider = Provider<Stream<b.DownloadEvent> Function()>((ref) => b.downloadEvents);

/// How often screens are told while songs download.
const downloadTickEvery = Duration(seconds: 2);

/// [songs] goes up when a song was queued, saved, failed or removed; [bytes] also
/// while one is coming in.
typedef DownloadTick = ({int songs, int bytes});

/// One steady tick while downloads run: the first two seconds after an event, then
/// at most every two seconds. A busy download list can never hold it back.
class DownloadTicker extends Notifier<DownloadTick> {
  @override
  DownloadTick build() {
    Timer? timer;
    var songs = false;
    StreamSubscription<b.DownloadEvent>? sub;
    ref.onDispose(() {
      timer?.cancel();
      unawaited(sub?.cancel());
    });
    try {
      sub = ref.watch(downloadEventsProvider)().listen((e) {
        songs |= e.kind != b.DownloadEventKind.progress;
        timer ??= Timer(downloadTickEvery, () {
          timer = null;
          state = (songs: state.songs + (songs ? 1 : 0), bytes: state.bytes + 1);
          songs = false;
        });
      }, onError: (Object _) {});
    } catch (_) {
      // No core (tests, start-up).
    }
    return (songs: 0, bytes: 0);
  }
}

final downloadTickProvider = NotifierProvider<DownloadTicker, DownloadTick>(DownloadTicker.new);

/// Reads [read] and reads it again after downloads change, at most every [every] and
/// never before the read under way is done (a slow one would never finish).
/// [bytes]: also while a song is coming in.
Future<T> followDownloads<T>(Ref ref, Future<T> Function() read, {Duration every = Duration.zero, bool bytes = false}) async {
  final since = Stopwatch()..start();
  var changed = false, done = false;
  Timer? wait;
  void go() {
    if (!changed || !done || wait != null) return;
    final left = every - since.elapsed;
    if (left <= Duration.zero) return ref.invalidateSelf();
    wait = Timer(left, ref.invalidateSelf);
  }

  ref.onDispose(() => wait?.cancel());
  ref.listen(downloadTickProvider.select((t) => bytes ? t.bytes : t.songs), (_, _) {
    changed = true;
    go();
  });
  try {
    return await read();
  } finally {
    done = true;
    if (ref.mounted) go();
  }
}
