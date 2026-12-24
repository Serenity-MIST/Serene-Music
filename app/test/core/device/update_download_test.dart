import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/update_download.dart';
import 'package:serene_music/diagnostics/apk_download.dart';

class _Calls extends UpdateDownloadCalls {
  _Calls(this.states);
  final List<Map<String, Object?>> states;
  final did = <String>[];
  bool startFails = false;
  @override
  bool get available => true;
  @override
  Future<void> start(Uri url, String name) async {
    did.add('start $name');
    if (startFails) throw StateError('x');
  }

  @override
  Future<Map<String, Object?>> status() async => states.length > 1 ? states.removeAt(0) : states.first;
  @override
  Future<bool> finish(String dest) async {
    did.add('finish');
    return true;
  }

  @override
  Future<void> cancel() async => did.add('cancel');
}

void main() {
  final dest = File('${Directory.systemTemp.path}/serene_none/a.apk');
  final url = Uri.parse('https://x/a.apk');
  late int fellBack;
  late List<String?> notes;
  late List<(int, int?)> seen;

  UpdateDownloader make(_Calls c) => UpdateDownloader(
    calls: c,
    every: const Duration(milliseconds: 1),
    log: (_) {},
    fallback: (u, d, {required onProgress, required cancel}) async => fellBack++,
  );
  Future<void> run(_Calls c, [DownloadCancel? cancel]) =>
      make(c).download(url, dest, onProgress: (g, t) => seen.add((g, t)), cancel: cancel ?? DownloadCancel(onNote: notes.add));
  setUp(() {
    fellBack = 0;
    notes = [];
    seen = [];
  });

  test('progress, a wait for the network, then done', () async {
    final c = _Calls([
      {'state': 'running', 'got': 0, 'total': -1},
      {'state': 'waiting', 'reason': 'network', 'got': 50, 'total': 100},
      {'state': 'waiting', 'reason': 'wifi', 'got': 50, 'total': 100},
      {'state': 'done', 'got': 100, 'total': 100},
    ]);
    await run(c);
    expect(c.did, ['start a.apk', 'finish']);
    expect(notes, ['Waiting for the network', 'Waiting for Wi-Fi', null]);
    expect(seen, [(0, null), (50, 100), (50, 100), (100, 100)]);
    expect(fellBack, 0);
  });

  test('the log says how far it is and why it waits, once each', () async {
    const mb = 1024 * 1024;
    final lines = <String>[];
    final c = _Calls([
      {'state': 'running', 'reason': '', 'got': 20 * mb, 'total': 60 * mb},
      {'state': 'running', 'reason': '', 'got': 21 * mb, 'total': 60 * mb},
      {'state': 'waiting', 'reason': 'network', 'got': 21 * mb, 'total': 60 * mb},
      {'state': 'waiting', 'reason': 'network', 'got': 21 * mb, 'total': 60 * mb},
      {'state': 'done', 'got': 60 * mb, 'total': 60 * mb},
    ]);
    await UpdateDownloader(calls: c, every: const Duration(milliseconds: 1), log: lines.add)
        .download(url, dest, onProgress: (_, _) {}, cancel: DownloadCancel());
    expect(lines, [
      "[update] Android's downloader has it",
      '[update] carrying on, running, 20.0 of 60.0 MB',
      '[update] waiting network, 21.0 of 60.0 MB',
      '[update] done, 60.0 of 60.0 MB',
    ]);
  });

  test("Android can't do it: the Dart downloader takes over", () async {
    await run(_Calls([{'state': 'done'}])..startFails = true);
    expect(fellBack, 1);
    final c = _Calls([{'state': 'failed', 'reason': ''}]);
    await run(c);
    expect(fellBack, 2);
    expect(c.did.last, 'cancel');
  });

  test('no space is said, not tried again', () async {
    await expectLater(run(_Calls([{'state': 'failed', 'reason': 'space'}])), throwsA(isA<DownloadFailure>()));
    expect(fellBack, 0);
  });

  test('cancel, here or in the notification, removes it', () async {
    final c = _Calls([{'state': 'gone'}]);
    await expectLater(run(c), throwsA(isA<DownloadCancelled>()));
    expect(c.did.last, 'cancel');

    final cancel = DownloadCancel();
    final c2 = _Calls([{'state': 'running', 'got': 1, 'total': 9}]);
    Future<void>.delayed(const Duration(milliseconds: 20), cancel.cancel);
    await expectLater(run(c2, cancel), throwsA(isA<DownloadCancelled>()));
    expect(c2.did.last, 'cancel');
    expect(fellBack, 0);
  });

  test('an earlier download is found again only for the same link', () async {
    final c = _Calls([{'state': 'waiting', 'url': 'https://x/a.apk'}]);
    expect(await make(c).hasOngoing('https://x/a.apk'), isTrue);
    expect(await make(c).hasOngoing('https://x/b.apk'), isFalse);
    expect(await make(_Calls([{'state': 'failed', 'url': 'https://x/a.apk'}])).hasOngoing('https://x/a.apk'), isFalse);
  });
}
