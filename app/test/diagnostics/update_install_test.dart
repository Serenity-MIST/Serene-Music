import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/apk_download.dart';
import 'package:serene_music/diagnostics/sha256.dart';
import 'package:serene_music/diagnostics/update_check.dart';

void main() {
  group('sha256', () {
    test('known values', () {
      expect(sha256Hex(const []), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
      expect(sha256Hex(utf8.encode('abc')), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
      expect(
        sha256Hex(utf8.encode('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq')),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
    });
    test('streaming in odd chunks matches one go', () {
      final data = List<int>.generate(1000, (i) => i % 251);
      final sink = Sha256Sink();
      for (var i = 0; i < data.length; i += 37) {
        sink.add(data.sublist(i, i + 37 > data.length ? data.length : i + 37));
      }
      expect(sink.finish(), sha256Hex(data));
    });
  });

  group('release assets', () {
    const assets = [
      ReleaseAsset(name: 'SereneMusic-0.2.0-universal.apk', url: 'u/uni', size: 30),
      ReleaseAsset(name: 'SereneMusic-0.2.0-arm64.apk', url: 'u/64', size: 20),
      ReleaseAsset(name: 'SereneMusic-0.2.0-armv7.apk', url: 'u/v7', size: 18),
      ReleaseAsset(name: 'notes.txt', url: 'u/n'),
    ];
    test('picks the phone ABI, else universal, else any apk', () {
      expect(pickApkAsset(assets, 'arm64-v8a')!.url, 'u/64');
      expect(pickApkAsset(assets, 'armeabi-v7a')!.url, 'u/v7');
      expect(pickApkAsset(assets, 'x86_64')!.url, 'u/uni');
      expect(pickApkAsset(assets, null)!.url, 'u/uni');
      const pc = ReleaseAsset(name: 'SereneMusic-1.1.1-x86_64.apk', url: 'u/pc', size: 1);
      expect(pickApkAsset([...assets, pc], 'x86_64')!.url, 'u/pc');
      expect(pickApkAsset([...assets, pc], 'arm64-v8a')!.url, 'u/64');
      expect(pickApkAsset([assets[1]], 'x86_64')!.url, 'u/64');
      expect(pickApkAsset([assets[3]], 'arm64-v8a'), isNull);
    });
    test('parseRelease keeps assets, sizes and note hashes', () {
      final h = 'a' * 64;
      final body = jsonEncode({
        'tag_name': 'v0.2.0',
        'html_url': 'https://x/r',
        'body': 'Hi\nsha256: $h',
        'assets': [
          {'name': 'a-arm64.apk', 'browser_download_url': 'https://x/a', 'size': 5},
        ],
      });
      final r = parseRelease(body, '0.1.0') as UpdateAvailable;
      expect(r.assets.single.size, 5);
      expect(r.hashes['*'], h);
      final back = UpdateAvailable.tryFromJson(jsonDecode(jsonEncode(r.toJson())))!;
      expect(back.assets.single.name, 'a-arm64.apk');
      expect(back.hashes['*'], h);
    });
    test('hashes can be named per file', () {
      final h1 = '1' * 64, h2 = '2' * 64;
      final m = parseNoteHashes('$h1  one.apk\nsha256: $h2 two.apk');
      expect(m['one.apk'], h1);
      expect(m['two.apk'], h2);
    });
  });

  test('release notes lose their markdown symbols', () {
    final out = plainReleaseNotes('## What is new\n\n- **Calmer** queue\n* a [link](http://x.y) here\n\n\n`code` and _soft_\nsha256: ${'b' * 64}\n---');
    expect(out.contains('#'), isFalse);
    expect(out.contains('*'), isFalse);
    expect(out.contains('`'), isFalse);
    expect(out.contains('http'), isFalse);
    expect(out.contains('b' * 64), isFalse);
    expect(out, contains('What is new'));
    expect(out, contains('• Calmer queue'));
    expect(out, contains('• a link here'));
    expect(out, contains('code and soft'));
  });

  group('download from a fake release server', () {
    late HttpServer server;
    late Directory tmp;
    final payload = List<int>.generate(300000, (i) => (i * 7) % 256);

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('serene_dl');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) async {
        if (req.uri.path == '/redirect') {
          req.response.redirect(Uri.parse('/file.apk'));
          return;
        }
        if (req.uri.path == '/missing') {
          req.response.statusCode = 404;
          await req.response.close();
          return;
        }
        if (req.uri.path == '/slow') {
          req.response.contentLength = payload.length;
          req.response.add(payload.sublist(0, 1000));
          await req.response.flush();
          await Future<void>.delayed(const Duration(seconds: 5));
          try {
            await req.response.close();
          } catch (_) {}
          return;
        }
        req.response.contentLength = payload.length;
        req.response.add(payload);
        await req.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    Uri u(String p) => Uri.parse('http://127.0.0.1:${server.port}$p');

    test('saves the file, follows a redirect and reports progress', () async {
      final f = File('${tmp.path}/a.apk');
      final seen = <(int, int?)>[];
      await httpDownload(u('/redirect'), f, onProgress: (g, t) => seen.add((g, t)), cancel: DownloadCancel());
      expect(await f.length(), payload.length);
      expect(seen.last, (payload.length, payload.length));
      await verifyDownload(f, expectedSize: payload.length, expectedSha256: sha256Hex(payload));
    });

    test('a 404 is one plain line', () async {
      final f = File('${tmp.path}/b.apk');
      await expectLater(
        httpDownload(u('/missing'), f, onProgress: (_, _) {}, cancel: DownloadCancel()),
        throwsA(isA<DownloadFailure>().having((e) => e.message, 'message', 'The update file was not found')),
      );
    });

    test('cancel stops a slow download', () async {
      final f = File('${tmp.path}/c.apk');
      final cancel = DownloadCancel();
      final run = httpDownload(u('/slow'), f, onProgress: (_, _) {}, cancel: cancel);
      Timer(const Duration(milliseconds: 400), cancel.cancel);
      await expectLater(run, throwsA(isA<DownloadCancelled>()));
    });

    test('size and checksum mismatches are rejected', () async {
      final f = File('${tmp.path}/d.apk')..writeAsBytesSync(payload);
      await expectLater(verifyDownload(f, expectedSize: payload.length + 1), throwsA(isA<DownloadFailure>()));
      await expectLater(verifyDownload(f, expectedSize: payload.length, expectedSha256: '0' * 64), throwsA(isA<DownloadFailure>()));
      await verifyDownload(f, expectedSize: payload.length, expectedSha256: sha256Hex(payload).toUpperCase());
    });
  });
}
