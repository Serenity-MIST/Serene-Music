import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/diagnostics/apk_download.dart';
import 'package:serene_music/diagnostics/app_version.dart' show fallbackAppVersion, runningVersionProvider;
import 'package:serene_music/diagnostics/apk_installer.dart';
import 'package:serene_music/diagnostics/sha256.dart';
import 'package:serene_music/diagnostics/update_check.dart';
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/update_card.dart';
import 'package:serene_music/ui/mobile/you/update_install.dart';
import 'package:serene_music/ui/mobile/you/update_providers.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';

final _payload = List<int>.generate(1000, (i) => (i * 13) % 256);

String _release({String notes = 'Calmer queue.', String? sha, int arm64Size = 1000, bool sideSha = false, String tag = 'v9.0.0'}) => jsonEncode({
  'tag_name': tag,
  'html_url': 'https://example.test/r',
  'body': sha == null ? notes : '$notes\nsha256: $sha',
  'assets': [
    {'name': 'SereneMusic-9.0.0-universal.apk', 'browser_download_url': 'http://fake/uni.apk', 'size': 2000},
    {'name': 'SereneMusic-9.0.0-arm64.apk', 'browser_download_url': 'http://fake/arm64.apk', 'size': arm64Size},
    {'name': 'SereneMusic-9.0.0-armv7.apk', 'browser_download_url': 'http://fake/armv7.apk', 'size': 900},
    if (sideSha) {'name': 'SereneMusic-9.0.0-arm64.apk.sha256', 'browser_download_url': 'http://fake/arm64.sha256', 'size': 80},
  ],
});

class FakeInstaller implements ApkInstaller {
  FakeInstaller({this.allowed = true, this.abi = 'arm64-v8a', this.installError});
  bool allowed;
  String? abi;
  Object? installError;
  final calls = <String>[];
  String? installedPath;
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async => calls.add('settings');
  @override
  Future<void> install(String apkPath) async {
    calls.add('install');
    if (installError != null) throw installError!;
    installedPath = apkPath;
  }

  @override
  Future<String?> deviceAbi() async => abi;
}

/// Writes [bytes] (or the default payload) and reports 50% then 100%.
class FakeDownloads {
  FakeDownloads({this.bytes});
  List<int>? bytes;
  Completer<void>? gate;
  final urls = <String>[];
  final progress = <(int, int?)>[];
  Future<void> call(Uri url, File dest, {required void Function(int, int?) onProgress, required DownloadCancel cancel}) async {
    urls.add(url.toString());
    final b = bytes ?? _payload;
    onProgress(b.length ~/ 2, b.length);
    progress.add((b.length ~/ 2, b.length));
    if (gate != null) {
      await gate!.future;
      if (cancel.isCancelled) throw const DownloadCancelled();
    }
    dest.writeAsBytesSync(b);
    onProgress(b.length, b.length);
    progress.add((b.length, b.length));
  }
}

class _Rig {
  _Rig({String? release, FakeInstaller? installer, FakeDownloads? downloads, FakeBackend? backend, Map<String, String> extraFiles = const {}})
    : release = release ?? _release(sha: sha256Hex(_payload)),
      installer = installer ?? FakeInstaller(),
      downloads = downloads ?? FakeDownloads(),
      backend = backend ?? FakeBackend() {
    dir = Directory.systemTemp.createTempSync('serene_upd');
    this.extraFiles.addAll(extraFiles);
  }
  String release;
  final FakeInstaller installer;
  final FakeDownloads downloads;
  final FakeBackend backend;
  final extraFiles = <String, String>{};
  late final Directory dir;
  final fetched = <Uri>[];

  List<Override> overridesWith({ApkInstaller? installer, ReleaseFetcher? fetcher}) => [
    runningVersionProvider.overrideWith((ref) async => fallbackAppVersion),
    youBackendProvider.overrideWithValue(backend),
    ...testStateOverrides,
    audioSettingsProvider.overrideWith(FakeAudio.new),
    privateSessionProvider.overrideWith(FakePrivate.new),
    releaseFetcherProvider.overrideWithValue(fetcher ?? (u) async {
      fetched.add(u);
      return extraFiles[u.toString()] ?? release;
    }),
    apkInstallerProvider.overrideWithValue(installer ?? this.installer),
    apkDownloaderProvider.overrideWithValue(downloads.call),
    updateDirProvider.overrideWithValue(() async => dir),
  ];

  List<Override> get overrides => overridesWith();

  ProviderContainer container() {
    final c = ProviderContainer(overrides: overrides);
    addTearDown(c.dispose);
    return c;
  }

  Widget app(Widget child) => ProviderScope(
    overrides: overrides,
    child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: SingleChildScrollView(child: child))),
  );

  void close() {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  StaggerIn.enabled = false;

  group('update flow', () {
    late _Rig rig;
    late ProviderContainer c;
    Future<void> found({_Rig? r}) async {
      await c.read(updateProvider.notifier).check();
      await c.read(updateDismissedProvider.future);
    }

    setUp(() {
      rig = _Rig();
      c = rig.container();
    });
    tearDown(() => rig.close());

    test('a saved repo setting is ignored: always asks the Serene repo', () async {
      rig.backend.settings['update_repo'] = '"evil/repo"';
      await found();
      expect(rig.fetched.single.toString(), 'https://api.github.com/repos/Serenity-MIST/Serene-Music/releases/latest');
      expect(c.read(updateProvider), isNotNull);
    });

    test('automatic check asks GitHub every start and stays silent on errors', () async {
      final n = c.read(updateProvider.notifier);
      await n.autoCheck();
      await n.autoCheck();
      expect(rig.fetched.length, 2);

      rig.backend.settings.remove('update_found'); // offline with nothing saved: silent
      final bad = ProviderContainer(overrides: rig.overridesWith(fetcher: (_) async => throw const SocketException('x')));
      addTearDown(bad.dispose);
      await bad.read(updateProvider.notifier).autoCheck();
      expect(bad.read(updateProvider), isNull);
    });

    test('picks the file for the phone ABI, else universal', () async {
      await found();
      await c.read(updateInstallProvider.notifier).start();
      expect(rig.downloads.urls.last, 'http://fake/arm64.apk');
      rig.installer.abi = 'x86_64';
      await c.read(updateInstallProvider.notifier).start();
      expect(rig.downloads.urls.last, 'http://fake/uni.apk');
    });

    test('downloads, verifies and hands the file to the installer', () async {
      await found();
      final seen = <InstallState>[];
      c.listen<InstallState>(updateInstallProvider, (_, n) => seen.add(n));
      await c.read(updateInstallProvider.notifier).start();
      expect(c.read(updateInstallProvider), isA<InstallHandedOff>());
      expect(rig.installer.calls, ['install']);
      expect(File(rig.installer.installedPath!).lengthSync(), 1000);
      final halves = seen.whereType<InstallDownloading>().map((d) => d.fraction).toList();
      expect(halves, containsAllInOrder([0.0, 0.5, 1.0]));
      expect(seen.whereType<InstallVerifying>(), isNotEmpty);
    });

    test('a wrong size is rejected and nothing is installed', () async {
      rig.release = _release(sha: sha256Hex(_payload), arm64Size: 1234);
      await found();
      await c.read(updateInstallProvider.notifier).start();
      final s = c.read(updateInstallProvider) as InstallFailed;
      expect(s.message, 'The download was incomplete. Try again');
      expect(rig.installer.calls, isEmpty);
      expect(rig.dir.listSync(), isEmpty);
    });

    test('a wrong sha256 in the notes is rejected', () async {
      rig.release = _release(sha: '0' * 64);
      await found();
      await c.read(updateInstallProvider.notifier).start();
      expect((c.read(updateInstallProvider) as InstallFailed).message, contains('checksum'));
      expect(rig.installer.calls, isEmpty);
    });

    test('a .sha256 file on the release is used, and a wrong one is rejected', () async {
      rig.release = _release(sideSha: true);
      rig.extraFiles['http://fake/arm64.sha256'] = '${sha256Hex(_payload)}  SereneMusic-9.0.0-arm64.apk\n';
      await found();
      await c.read(updateInstallProvider.notifier).start();
      expect(c.read(updateInstallProvider), isA<InstallHandedOff>());

      rig.extraFiles['http://fake/arm64.sha256'] = '${'f' * 64}  x.apk';
      await c.read(updateInstallProvider.notifier).start();
      expect(c.read(updateInstallProvider), isA<InstallFailed>());
    });

    test('with no checksum given, only the size is checked', () async {
      rig.release = _release();
      await found();
      await c.read(updateInstallProvider.notifier).start();
      expect(c.read(updateInstallProvider), isA<InstallHandedOff>());
    });

    test('cancel mid-download goes back to the start and removes the file', () async {
      rig.downloads.gate = Completer<void>();
      await found();
      final n = c.read(updateInstallProvider.notifier);
      final run = n.start();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      expect(c.read(updateInstallProvider), isA<InstallDownloading>());
      n.cancel();
      rig.downloads.gate!.complete();
      await run;
      expect(c.read(updateInstallProvider), isA<InstallIdle>());
      expect(rig.installer.calls, isEmpty);
      expect(rig.dir.listSync(), isEmpty);
    });

    test('a download cut off by a restart carries on by itself; without a part nothing starts', () async {
      await found();
      c.read(updateInstallProvider);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(rig.downloads.urls, isEmpty);

      final a = pickApkAsset((c.read(updateProvider)! as UpdateAvailable).assets, await rig.installer.deviceAbi())!;
      final part = '${rig.dir.path}/${a.name}.part';
      File(part).writeAsBytesSync([1]);
      File('$part.json').writeAsStringSync(jsonEncode({'url': a.url, 'validator': '"x"', 'total': 9}));
      File('${rig.dir.path}/${a.name}.asked').writeAsStringSync('');
      final again = rig.container();
      await again.read(updateProvider.notifier).check();
      again.read(updateInstallProvider);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(rig.downloads.urls, [a.url]);
      expect(again.read(updateInstallProvider), isA<InstallHandedOff>());
    });

    test('not allowed: asks first, then installs after the person comes back', () async {
      rig.installer.allowed = false;
      await found();
      final n = c.read(updateInstallProvider.notifier);
      await n.start();
      expect(c.read(updateInstallProvider), isA<InstallNeedsPermission>());
      expect(rig.downloads.urls, isEmpty);
      await n.openSettings();
      expect(rig.installer.calls, ['settings']);
      expect(c.read(updateInstallProvider), isA<InstallWaitingForSwitch>());
      // Back without the switch: asked again, nothing installed.
      await n.resumed();
      expect(c.read(updateInstallProvider), isA<InstallNeedsPermission>());
      await n.openSettings();
      rig.installer.allowed = true;
      await n.resumed();
      expect(rig.installer.calls, ['settings', 'settings', 'install']);
      expect(c.read(updateInstallProvider), isA<InstallHandedOff>());
    });

    test('the placeholder installer says so in one plain line', () async {
      rig.installer.installError = StateError(installUnavailableLine);
      await found();
      await c.read(updateInstallProvider.notifier).start();
      expect((c.read(updateInstallProvider) as InstallFailed).message, "Installing isn't available in this build yet");

      final plain = ProviderContainer(overrides: rig.overridesWith(installer: const UnavailableApkInstaller()));
      addTearDown(plain.dispose);
      await plain.read(updateProvider.notifier).check();
      await plain.read(updateInstallProvider.notifier).start();
      expect(plain.read(updateInstallProvider), isA<InstallNeedsPermission>());
      await plain.read(updateInstallProvider.notifier).openSettings();
      expect((plain.read(updateInstallProvider) as InstallFailed).message, installUnavailableLine);
    });

    test('Not now hides the card until a newer version appears', () async {
      await found();
      expect(c.read(updateOfferProvider)?.version, '9.0.0');
      await c.read(updateDismissedProvider.notifier).dismiss('9.0.0');
      expect(c.read(updateOfferProvider), isNull);
      expect(rig.backend.settings['update_dismissed'], '"9.0.0"');
      rig.release = _release(tag: 'v9.1.0');
      await c.read(updateProvider.notifier).autoCheck();
      expect(c.read(updateOfferProvider)?.version, '9.1.0');
    });
  });

  group('update card', () {
    testWidgets('shows the version and plain release notes, folding long ones', (t) async {
      final rig = _Rig(release: _release(notes: '## New\n- **Calmer** queue\n- Faster start\n- Softer fades\n- Fewer taps\n- Smaller app\n- Better sleep timer'));
      addTearDown(rig.close);
      await t.pumpWidget(rig.app(const UpdateCard()));
      await _settle(t);
      expect(find.byKey(const Key('updateCard')), findsNothing);
      final c = ProviderScope.containerOf(t.element(find.byType(UpdateCard)));
      await c.read(updateProvider.notifier).check();
      await _settle(t);
      expect(find.text('Update available · v9.0.0'), findsOneWidget);
      final notes = t.widget<Text>(find.byKey(const Key('updateNotes')));
      expect(notes.data, isNot(contains('#')));
      expect(notes.data, isNot(contains('*')));
      expect(notes.maxLines, 4);
      await t.tap(find.text('Show more'));
      await _settle(t);
      expect(t.widget<Text>(find.byKey(const Key('updateNotes'))).maxLines, isNull);
      expect(find.text('Show less'), findsOneWidget);
    });

    testWidgets('Not now hides it, and it stays hidden after a restart', (t) async {
      final backend = FakeBackend();
      final rig = _Rig(backend: backend);
      addTearDown(rig.close);
      await t.pumpWidget(rig.app(const UpdateCard()));
      await ProviderScope.containerOf(t.element(find.byType(UpdateCard))).read(updateProvider.notifier).check();
      await _settle(t);
      expect(find.byKey(const Key('updateCard')), findsOneWidget);
      await t.tap(find.text('Not now'));
      await _settle(t);
      expect(find.byKey(const Key('updateCard')), findsNothing);

      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(rig.app(const UpdateCard()));
      await ProviderScope.containerOf(t.element(find.byType(UpdateCard))).read(updateProvider.notifier).autoCheck();
      await _settle(t);
      expect(find.byKey(const Key('updateCard')), findsNothing);
    });

    testWidgets('not allowed: dialog, settings button, then installs after coming back', (t) async {
      final rig = _Rig(installer: FakeInstaller(allowed: false));
      addTearDown(rig.close);
      await t.pumpWidget(rig.app(const UpdateCard()));
      final c = ProviderScope.containerOf(t.element(find.byType(UpdateCard)));
      await c.read(updateProvider.notifier).check();
      await _settle(t);
      await t.runAsync(() async {
        await t.tap(find.byKey(const Key('updateInstall')));
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      await _settle(t);
      expect(find.text('Allow installs'), findsOneWidget);
      expect(find.text('Open settings'), findsOneWidget);
      expect(rig.installer.calls, isEmpty);
      await t.tap(find.text('Open settings'));
      await _settle(t);
      // The dialog was opened from the real-async part above, so let its follow-up run.
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
      await _settle(t);
      expect(rig.installer.calls, ['settings']);
      expect(find.text('Allow installs'), findsNothing);
      expect(find.text('Turn the switch on, then come back here.'), findsOneWidget);

      rig.installer.allowed = true;
      await t.runAsync(() async {
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        for (var i = 0; i < 30 && rig.installer.installedPath == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await _settle(t);
      expect(rig.installer.calls, ['settings', 'install']);
      expect(find.text('The installer is open. Confirm there to finish.'), findsOneWidget);
    });

    testWidgets('shows progress as percent and MB, with a working Cancel', (t) async {
      final downloads = FakeDownloads(bytes: List<int>.filled(1048576 * 2, 7))..gate = Completer<void>();
      final rig = _Rig(downloads: downloads, release: _release(arm64Size: 1048576 * 2));
      addTearDown(rig.close);
      await t.pumpWidget(rig.app(const UpdateCard()));
      final c = ProviderScope.containerOf(t.element(find.byType(UpdateCard)));
      await c.read(updateProvider.notifier).check();
      await _settle(t);
      await t.runAsync(() async {
        await t.tap(find.byKey(const Key('updateInstall')));
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      await _settle(t);
      expect(find.text('50% · 1.0 of 2.0 MB'), findsOneWidget);
      await t.runAsync(() async {
        await t.tap(find.text('Cancel'));
        downloads.gate!.complete();
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      await _settle(t);
      expect(find.byKey(const Key('updateInstall')), findsOneWidget);
      expect(rig.installer.calls, isEmpty);
    });

    testWidgets('an install error is one plain line with Retry', (t) async {
      final rig = _Rig(installer: FakeInstaller(installError: StateError(installUnavailableLine)));
      addTearDown(rig.close);
      await t.pumpWidget(rig.app(const UpdateCard()));
      final c = ProviderScope.containerOf(t.element(find.byType(UpdateCard)));
      await c.read(updateProvider.notifier).check();
      await _settle(t);
      await t.runAsync(() async {
        await t.tap(find.byKey(const Key('updateInstall')));
        await Future<void>.delayed(const Duration(milliseconds: 800));
      });
      await _settle(t);
      expect(find.text("Installing isn't available in this build yet"), findsOneWidget);
      expect(find.byKey(const Key('updateRetry')), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
    });
  });

  group('profile start-up cost', () {
    testWidgets('the all-time scan waits until the Profile tab is in front', (t) async {
      t.view.physicalSize = const Size(800, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final b = FakeBackend();
      final shown = ValueNotifier(false);
      addTearDown(shown.dispose);
      await t.pumpWidget(ProviderScope(
        overrides: [
          youBackendProvider.overrideWithValue(b),
          ...testStateOverrides,
          audioSettingsProvider.overrideWith(FakeAudio.new),
          privateSessionProvider.overrideWith(FakePrivate.new),
        ],
        child: MaterialApp(
          theme: sereneTheme(),
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: shown,
              builder: (_, on, _) => TickerMode(enabled: on, child: const ProfilePage()),
            ),
          ),
        ),
      ));
      await _settle(t);
      await _settle(t);
      // Built, but hidden (as under another tab): the whole-history scan is not asked for.
      expect(find.byKey(const Key('allTime')), findsOneWidget);
      expect(find.text('...'), findsOneWidget);
      expect(b.lastStatsKind, isNull);
      expect(b.lastPeriod, isNull);

      shown.value = true;
      await _settle(t);
      await _settle(t);
      expect(b.lastStatsKind, isNotNull);
      expect(find.text('3 h 20 min'), findsOneWidget);
    });

    testWidgets('shown straight away, it asks only after the first frame', (t) async {
      t.view.physicalSize = const Size(800, 4000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final b = FakeBackend();
      await t.pumpWidget(ProviderScope(
        overrides: [
          youBackendProvider.overrideWithValue(b),
          ...testStateOverrides,
          audioSettingsProvider.overrideWith(FakeAudio.new),
          privateSessionProvider.overrideWith(FakePrivate.new),
        ],
        child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: ProfilePage())),
      ));
      expect(b.lastStatsKind, isNull);
      await _settle(t);
      expect(b.lastStatsKind, isNotNull);
    });
  });
}
