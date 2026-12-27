import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/quiet_installer.dart';
import 'package:serene_music/diagnostics/apk_download.dart';
import 'package:serene_music/diagnostics/apk_installer.dart';
import 'package:serene_music/diagnostics/app_version.dart';
import 'package:serene_music/diagnostics/sha256.dart';
import 'package:serene_music/ui/mobile/you/update_install.dart';
import 'package:serene_music/ui/mobile/you/update_providers.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import 'fakes.dart';

final _payload = List<int>.generate(4000, (i) => i % 251);

class _Quiet extends QuietInstaller {
  bool able = true, free = true;
  final did = <String>[];
  final changes = StreamController<void>.broadcast();
  @override
  Future<bool> can() async => able;
  @override
  Future<bool> freeNetwork() async => free;
  @override
  Stream<void> get networkChanges => changes.stream;
  String _n(String p) => p.split('/').last;
  @override
  Future<void> now(String path) async => did.add('now ${_n(path)}');
  @override
  Future<void> later(String path) async => did.add('later ${_n(path)}');
  @override
  Future<void> never() async => did.add('never');
}

class _Installer implements ApkInstaller {
  final installed = <String>[];
  @override
  Future<bool> canInstall() async => true;
  @override
  Future<String?> deviceAbi() async => 'arm64-v8a';
  @override
  Future<void> install(String path) async => installed.add(path);
  @override
  Future<void> openInstallSettings() async {}
}

void main() {
  late _Quiet quiet;
  late _Installer installer;
  late Directory dir;
  late ProviderContainer c;
  late List<String> fetched;
  late List<InstallState> seen;
  Completer<void>? gate;
  var version = '99.0.0';
  var online = true;

  String release() => jsonEncode({
    'tag_name': 'v$version',
    'body': 'New.\n\n${sha256Hex(_payload)}  S-$version-arm64.apk',
    'assets': [
      {'name': 'S-$version-arm64.apk', 'size': _payload.length, 'browser_download_url': 'https://x.test/S-$version-arm64.apk'},
    ],
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 120));

  ApkDownloader loader(String who) => (url, dest, {required onProgress, required cancel}) async {
    fetched.add(who);
    onProgress(10, _payload.length);
    if (gate != null) {
      while (!gate!.isCompleted && !cancel.isCancelled) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      if (cancel.isCancelled) throw const DownloadCancelled();
    }
    dest.writeAsBytesSync(_payload);
  };

  setUp(() {
    quiet = _Quiet();
    installer = _Installer();
    dir = Directory.systemTemp.createTempSync('serene_quiet');
    fetched = [];
    seen = [];
    gate = null;
    version = '99.0.0';
    online = true;
    c = ProviderContainer(overrides: [
      runningVersionProvider.overrideWith((ref) async => fallbackAppVersion),
      youBackendProvider.overrideWithValue(FakeBackend()),
      releaseFetcherProvider.overrideWithValue((u) async => online ? release() : throw const SocketException('off')),
      apkInstallerProvider.overrideWithValue(installer),
      apkDownloaderProvider.overrideWithValue(loader('asked')),
      quietDownloaderProvider.overrideWithValue(loader('quiet')),
      quietInstallerProvider.overrideWithValue(quiet),
      updateDirProvider.overrideWithValue(() async => dir),
    ]);
    c.listen(updateInstallProvider, (_, s) => seen.add(s), fireImmediately: true);
    c.listen(updateCardProvider, (_, _) {});
  });
  tearDown(() {
    c.dispose();
    dir.deleteSync(recursive: true);
  });
  Future<void> check() async {
    await c.read(updateProvider.notifier).check();
    await settle();
  }

  test('fetched by itself with no card, then ready for a restart or for closing', () async {
    gate = Completer();
    await check();
    expect(c.read(updateInstallProvider), isA<InstallDownloading>());
    expect(c.read(updateCardProvider), isNull);
    expect(c.read(updateReadyProvider), isFalse);
    gate!.complete();
    await settle();
    expect(fetched, ['quiet']);
    expect(seen.whereType<InstallDownloading>().every((s) => s.quiet), isTrue);
    expect(c.read(updateReadyProvider), isTrue);
    expect(c.read(updateCardProvider), isNotNull);
    expect(quiet.did, ['later S-99.0.0-arm64.apk']);
    expect(installer.installed, isEmpty);

    unawaited(c.read(updateInstallProvider.notifier).start());
    await settle();
    expect(quiet.did.last, 'now S-99.0.0-arm64.apk');
    expect(c.read(updateInstallProvider), isA<InstallRestarting>());
  });

  test('"Not now" also stops it going in on closing', () async {
    await check();
    await c.read(updateDismissedProvider.notifier).dismiss('99.0.0');
    await settle();
    expect(quiet.did.last, 'never');
    expect(c.read(updateReadyProvider), isFalse);
  });

  test('a check without internet leaves a ready update ready', () async {
    await check();
    online = false;
    await check();
    expect(c.read(updateReadyProvider), isTrue);
    expect(quiet.did, ['later S-99.0.0-arm64.apk']);
  });

  test('never on mobile data; stops when Wi-Fi goes and carries on when it is back', () async {
    quiet.free = false;
    await check();
    expect(fetched, isEmpty);
    expect(c.read(updateInstallProvider), isA<InstallIdle>());
    expect(c.read(updateCardProvider), isNotNull);

    gate = Completer();
    quiet.free = true;
    quiet.changes.add(null);
    await settle();
    expect(c.read(updateInstallProvider), isA<InstallDownloading>());
    quiet.free = false;
    quiet.changes.add(null);
    await settle();
    expect(c.read(updateInstallProvider), isA<InstallIdle>());
    gate!.complete();
    quiet.free = true;
    quiet.changes.add(null);
    await settle();
    expect(fetched, ['quiet', 'quiet']);
    expect(c.read(updateInstallProvider), isA<InstallReady>());
  });

  test('asked for on mobile data: fetched at once, then ready', () async {
    quiet.free = false;
    await check();
    await c.read(updateInstallProvider.notifier).start();
    expect(fetched, ['asked']);
    expect(c.read(updateInstallProvider), isA<InstallReady>());
    expect(dir.listSync().where((f) => f.path.endsWith('.asked')), isEmpty);
  });

  test('a phone that can not do it keeps the card and the install screen', () async {
    quiet.able = false;
    await check();
    expect(fetched, isEmpty);
    await c.read(updateInstallProvider.notifier).start();
    expect(installer.installed, hasLength(1));
    expect(c.read(updateInstallProvider), isA<InstallHandedOff>());
  });

  test('a newer version replaces the one that was ready', () async {
    await check();
    version = '99.0.1';
    await check();
    expect((c.read(updateInstallProvider) as InstallReady).version, '99.0.1');
    expect(quiet.did, ['later S-99.0.0-arm64.apk', 'never', 'later S-99.0.1-arm64.apk']);
    expect([for (final f in dir.listSync()) f.path.split('/').last], ['S-99.0.1-arm64.apk']);
  });

  test('a cancel that keeps the part leaves it for the next try', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((q) async {
      q.response.headers.set('etag', '"a"');
      q.response.contentLength = 1000;
      q.response.add(List.filled(100, 1));
      await q.response.flush();
    });
    for (final keep in [true, false]) {
      final f = File('${dir.path}/p$keep.apk');
      final url = Uri.parse('http://127.0.0.1:${server.port}/a');
      final cancel = DownloadCancel();
      Timer(const Duration(milliseconds: 100), () => cancel.cancel(keepPart: keep));
      await expectLater(httpDownload(url, f, onProgress: (_, _) {}, cancel: cancel), throwsA(isA<DownloadCancelled>()));
      expect(await hasPartOf(f, '$url'), keep);
    }
    await server.close(force: true);
  });
}
