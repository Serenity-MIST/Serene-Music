import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/update_download.dart';
import 'package:serene_music/diagnostics/apk_download.dart';

class _Calls extends UpdateDownloadCalls {
  final did = <String>[];
  bool ok = true;
  bool broken = false;
  @override
  bool get available => true;
  @override
  Future<bool> show(int percent) async {
    did.add('show $percent');
    if (broken) throw StateError('x');
    return ok;
  }

  @override
  Future<void> stop() async => did.add('stop');
}

void main() {
  const mb = 1024 * 1024;
  final dest = File('${Directory.systemTemp.path}/serene_none/a.apk');
  final url = Uri.parse('https://x/a.apk');
  late _Calls calls;
  late List<String> lines;
  late List<String?> notes;
  setUp(() {
    calls = _Calls();
    lines = [];
    notes = [];
  });

  Future<void> run(ApkDownloader fetch) => UpdateDownloader(calls: calls, fetch: fetch, log: lines.add)
      .download(url, dest, onProgress: (_, _) {}, cancel: DownloadCancel(onNote: notes.add));

  test('it is fetched at once, kept going while hidden, and let go at the end', () async {
    await run((u, d, {required onProgress, required cancel}) async {
      cancel.note(null);
      for (final got in [0, 0, 30 * mb, 30 * mb + 1, 60 * mb]) {
        onProgress(got, 60 * mb);
      }
    });
    expect(calls.did, ['show 0', 'show 50', 'show 100', 'stop']);
    expect(notes, ['Connecting...', null]);
    expect(lines, [
      '[update] download started',
      '[update] 0.0 of 60.0 MB after 0 s',
      '[update] 30.0 of 60.0 MB after 0 s',
      '[update] 60.0 of 60.0 MB after 0 s',
    ]);
  });

  test('the service stops after a failure or a cancel too', () async {
    await expectLater(run((u, d, {required onProgress, required cancel}) async => throw const DownloadFailure('No')), throwsA(isA<DownloadFailure>()));
    expect(calls.did, ['show 0', 'stop']);
    calls.did.clear();
    await expectLater(run((u, d, {required onProgress, required cancel}) async => throw const DownloadCancelled()), throwsA(isA<DownloadCancelled>()));
    expect(calls.did, ['show 0', 'stop']);
    expect(lines.last, '[update] cancelled');
  });

  test('Android refusing the service never stops the download', () async {
    for (final broken in [false, true]) {
      calls = _Calls()
        ..ok = false
        ..broken = broken;
      lines = [];
      var done = false;
      await run((u, d, {required onProgress, required cancel}) async {
        onProgress(1, 2);
        done = true;
      });
      expect(done, isTrue);
      expect(lines.where((l) => l.contains('while hidden')), hasLength(1));
    }
  });
}
