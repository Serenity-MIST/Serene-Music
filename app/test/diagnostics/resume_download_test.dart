import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/apk_download.dart';

List<int> _bytes(int seed) => List<int>.generate(300000, (i) => (i * 7 + seed) % 256);

/// A release server that misbehaves on order.
class _Server {
  late final HttpServer http;
  List<int> file = _bytes(1);
  String? etag = '"one"';

  /// Cut the connection after this many bytes, once per entry.
  final cuts = <int>[];
  bool ignoresRange = false;
  bool ignoresIfRange = false;
  final statuses = <int>[]; // answers to give first
  final asked = <String?>[]; // the Range of each request
  void Function()? afterCut;

  Future<void> start() async {
    http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    http.listen(_serve);
  }

  Uri url([String p = '/a.apk']) => Uri.parse('http://127.0.0.1:${http.port}$p');

  Future<void> _serve(HttpRequest q) async {
    if (q.uri.path == '/go') return q.response.redirect(Uri.parse('/a.apk'));
    final range = q.headers.value('range');
    asked.add(range);
    final r = q.response;
    if (statuses.isNotEmpty) {
      r.statusCode = statuses.removeAt(0);
      return r.close().then((_) {});
    }
    var from = 0;
    final sameFile = ignoresIfRange || q.headers.value('if-range') == etag;
    if (range != null && !ignoresRange && sameFile) {
      from = int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)![1]!);
      r.statusCode = 206;
      r.headers.set('content-range', 'bytes $from-${file.length - 1}/${file.length}');
    }
    if (etag != null) r.headers.set('etag', etag!);
    final body = file.sublist(from);
    r.contentLength = body.length;
    if (cuts.isEmpty) {
      r.add(body);
      await r.close();
      return;
    }
    final cut = cuts.removeAt(0);
    final socket = await r.detachSocket();
    socket.add(body.sublist(0, cut));
    await socket.flush();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    socket.destroy();
    afterCut?.call();
  }
}

void main() {
  late _Server s;
  late Directory tmp;
  late File dest;
  final notes = <String?>[];

  setUp(() async {
    s = _Server();
    await s.start();
    tmp = await Directory.systemTemp.createTemp('serene_resume');
    dest = File('${tmp.path}/a.apk');
    notes.clear();
  });
  tearDown(() async {
    await s.http.close(force: true);
    await tmp.delete(recursive: true);
  });

  Future<List<int>> get({DownloadCancel? cancel, Duration giveUp = const Duration(minutes: 10), String path = '/a.apk'}) async {
    final seen = <int>[];
    await httpDownload(
      s.url(path),
      dest,
      onProgress: (g, t) => seen.add(g),
      cancel: cancel ?? DownloadCancel(onNote: notes.add),
      giveUpAfter: giveUp,
      firstWait: const Duration(milliseconds: 20),
    );
    return seen;
  }

  test('a connection cut twice carries on from where it was', () async {
    s.cuts.addAll([100000, 50000]);
    final seen = await get();
    expect(await dest.readAsBytes(), s.file);
    expect(s.asked, [null, 'bytes=100000-', 'bytes=150000-']);
    expect(seen.last, s.file.length);
    expect(notes, ['Waiting for the network', null, 'Waiting for the network', null]);
    expect(tmp.listSync().length, 1, reason: 'no part files left');
  });

  test('it carries on through a redirect too (GitHub sends every request to its CDN)', () async {
    s.cuts.add(100000);
    await get(path: '/go');
    expect(await dest.readAsBytes(), s.file);
    expect(s.asked.last, 'bytes=100000-');
  });

  test('a file that changed meanwhile starts over, never joined', () async {
    s.cuts.add(100000);
    s.afterCut = () {
      s.file = _bytes(9);
      s.etag = '"two"';
    };
    await get();
    expect(await dest.readAsBytes(), _bytes(9));
  });

  test('a changed file is caught even when the server ignores If-Range', () async {
    s.ignoresIfRange = true;
    s.cuts.add(100000);
    s.afterCut = () {
      s.file = _bytes(9);
      s.etag = '"two"';
    };
    await get();
    expect(await dest.readAsBytes(), _bytes(9));
    expect(s.asked, [null, 'bytes=100000-', null]);
  });

  test('a server that ignores Range: the whole file again, still right', () async {
    s.ignoresRange = true;
    s.cuts.add(100000);
    await get();
    expect(await dest.readAsBytes(), s.file);
  });

  test('a server with no ETag: no guess, the whole file again', () async {
    s.etag = null;
    s.cuts.add(100000);
    await get();
    expect(await dest.readAsBytes(), s.file);
    expect(s.asked, [null, null]);
  });

  test('416 throws the part away and starts over', () async {
    s.cuts.add(100000);
    s.afterCut = () => s.statuses.add(416);
    await get();
    expect(await dest.readAsBytes(), s.file);
    expect(s.asked, [null, 'bytes=100000-', null]);
  });

  test('a busy server (503) is asked again', () async {
    s.statuses.addAll([503, 503]);
    await get();
    expect(await dest.readAsBytes(), s.file);
  });

  test('giving up keeps the part, and Retry (or a new start) uses it', () async {
    s.cuts.add(100000);
    s.afterCut = () => s.statuses.addAll(List.filled(50, 503));
    await expectLater(get(giveUp: const Duration(milliseconds: 200)), throwsA(isA<DownloadFailure>()));
    expect(await dest.exists(), isFalse);
    expect(await File('${dest.path}.part').length(), 100000);
    s.statuses.clear();
    s.asked.clear();
    final seen = await get();
    expect(s.asked, ['bytes=100000-']);
    expect(seen.first, 100000);
    expect(await dest.readAsBytes(), s.file);
  });

  test('a part is found again after a restart, only for the same link', () async {
    s.cuts.addAll([100000]);
    final cancel = DownloadCancel();
    final lines = <String>[];
    final link = s.url();
    s.afterCut = () => unawaited(s.http.close(force: true));
    await expectLater(
      httpDownload(link, dest, onProgress: (_, _) {}, cancel: cancel, giveUpAfter: const Duration(milliseconds: 60), firstWait: const Duration(milliseconds: 20), log: lines.add),
      throwsA(isA<DownloadFailure>()),
    );
    expect(await hasPartOf(dest, '$link'), isTrue);
    expect(await hasPartOf(dest, 'https://x/b.apk'), isFalse);
    expect(await hasPartOf(File('${tmp.path}/b.apk'), '$link'), isFalse);
    expect(lines.first, startsWith('connection broke (cut off) at 0.1 MB'));
  });

  test('a part of another link is not used', () async {
    File('${dest.path}.part').writeAsBytesSync(_bytes(5).sublist(0, 1000));
    File('${dest.path}.part.json').writeAsStringSync(jsonEncode({'url': 'http://x/old.apk', 'validator': '"one"', 'total': 300000}));
    File('${tmp.path}/old.apk.part').writeAsBytesSync([1]);
    await get();
    expect(await dest.readAsBytes(), s.file);
    expect(tmp.listSync().length, 1);
  });

  test('cancel while waiting stops at once and removes the part', () async {
    s.cuts.add(100000);
    s.afterCut = () => s.statuses.addAll(List.filled(50, 503));
    late DownloadCancel c;
    c = DownloadCancel(onNote: (n) {
      if (n != null) Timer(const Duration(milliseconds: 10), c.cancel);
    });
    await expectLater(get(cancel: c), throwsA(isA<DownloadCancelled>()));
    expect(tmp.listSync(), isEmpty);
  });
}
