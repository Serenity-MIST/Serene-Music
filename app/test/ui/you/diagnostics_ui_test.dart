import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/diagnostics/app_version.dart' show loadAppVersion, runningVersionProvider;
import 'package:serene_music/diagnostics/crash_log.dart';
import 'package:serene_music/diagnostics/update_check.dart' show ReleaseFetcher, UpdateAvailable, UpdateUpToDate;
import 'package:serene_music/ui/mobile/you/update_install.dart';
import 'package:serene_music/ui/mobile/you/about_section.dart';
import 'package:serene_music/ui/mobile/you/crash_log_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/update_providers.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import 'fakes.dart';

/// In-memory log so the page test needs no real file work.
class _MemLog extends CrashLog {
  _MemLog(this.items) : super(Directory('unused'));
  List<CrashEntry> items;
  @override
  Future<List<CrashEntry>> read() async => items;
  @override
  Future<void> clear() async => items = [];
}

class _PrivateOn extends PrivateSessionNotifier {
  @override
  Future<bool> build() async => true;
}

/// `version:` from pubspec.yaml, without the build number.
final pubspecVersion = File('pubspec.yaml').readAsLinesSync().firstWhere((l) => l.startsWith('version:')).substring(8).trim().split('+').first;

const _release = '{"tag_name":"v9.0.0","html_url":"https://example.test/r","body":"n","assets":[]}';

Widget app(Widget child, FakeBackend b, {List<Override> extra = const [], bool priv = false}) => ProviderScope(
  overrides: [
    youBackendProvider.overrideWithValue(b),
    ...testStateOverrides,
    audioSettingsProvider.overrideWith(FakeAudio.new),
    privateSessionProvider.overrideWith(priv ? _PrivateOn.new : FakePrivate.new),
    runningVersionProvider.overrideWith((ref) => loadAppVersion()),
    ...extra,
  ],
  child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: child)),
);

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 50));
}

void main() {
  setUpAll(() => PackageInfo.setMockInitialValues(appName: 'Serene', packageName: 'x', version: pubspecVersion, buildNumber: '1', buildSignature: ''));
  StaggerIn.enabled = false;
  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(800, 4000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('crash log page: empty state', (t) async {
    tall(t);
    await t.pumpWidget(app(const CrashLogPage(), FakeBackend(), extra: [crashLogProvider.overrideWithValue(null)]));
    await settle(t);
    expect(find.text('No crashes logged'), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
  });

  testWidgets('crash log page: newest first, clear asks first', (t) async {
    tall(t);
    final log = _MemLog([
      CrashEntry(time: DateTime.utc(2026, 1, 2), version: '0.1.0', error: 'newer failure', stack: 's'),
      CrashEntry(time: DateTime.utc(2026, 1, 1), version: '0.1.0', error: 'older failure', stack: 's'),
    ]);
    await t.pumpWidget(app(const CrashLogPage(), FakeBackend(), extra: [crashLogProvider.overrideWithValue(log)]));
    await settle(t);
    final newer = t.getTopLeft(find.text('newer failure')).dy;
    final older = t.getTopLeft(find.text('older failure')).dy;
    expect(newer, lessThan(older));
    expect(find.text('Copy'), findsOneWidget);
    expect(find.text('Share'), findsOneWidget);

    await t.tap(find.text('Clear'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('Clear the crash log?'), findsOneWidget);
    expect((await log.read()), hasLength(2)); // nothing cleared yet
    await t.tap(find.text('Cancel'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect((await log.read()), hasLength(2));

    await t.tap(find.text('Clear'));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    await t.tap(find.widgetWithText(PrimaryButton, 'Clear'));
    await settle(t);
    expect(find.text('No crashes logged'), findsOneWidget);
  });

  testWidgets('about page: has no update source field and asks the Serene repo even with a saved one', (t) async {
    tall(t);
    Uri? fetched;
    final b = FakeBackend()..settings['update_repo'] = '"evil/repo"';
    await t.pumpWidget(app(const AboutPage(), b, extra: [
      releaseFetcherProvider.overrideWithValue((u) async {
        fetched = u;
        return _release;
      }),
    ]));
    await settle(t);
    expect(find.text('About Serene'), findsOneWidget);
    expect(find.textContaining('Update source'), findsNothing);
    expect(find.text('Save'), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Tap to check'), findsOneWidget);
    expect(find.text(pubspecVersion), findsOneWidget);
    expect(find.text('0.9.9-core'), findsOneWidget);
    expect(find.text('MIT'), findsOneWidget);
    await t.tap(find.text('Check for updates'));
    await settle(t);
    expect(fetched.toString(), 'https://api.github.com/repos/Serenity-MIST/Serene-Music/releases/latest');
    expect(find.text('Version 9.0.0 is available · tap to install'), findsOneWidget);
  });

  testWidgets('about page: beta updates is off, and turning it on asks for betas', (t) async {
    tall(t);
    final b = FakeBackend();
    final asked = <String>[];
    await t.pumpWidget(app(const AboutPage(), b, extra: [
      releaseFetcherProvider.overrideWithValue((u) async {
        asked.add(u.path + (u.hasQuery ? '?' : ''));
        return u.hasQuery ? '[{"tag_name":"v9.1.0-beta.1","prerelease":true,"html_url":"h","assets":[]}]' : _release;
      }),
    ]));
    await settle(t);
    expect(t.widget<ToggleRow>(find.byKey(const Key('betaUpdates'))).value, isFalse);
    await t.tap(find.text('Check for updates'));
    await settle(t);
    expect(asked.single, endsWith('/releases/latest'));
    await t.tap(find.byKey(const Key('betaUpdates')));
    await settle(t);
    expect(asked.last, endsWith('/releases?'));
    expect(b.settings['update_beta'], 'true');
    expect(find.text('Beta 9.1.0-beta.1 is available · tap to install'), findsOneWidget);
    await t.tap(find.byKey(const Key('betaUpdates')));
    await settle(t);
    expect(find.text('Version 9.0.0 is available · tap to install'), findsOneWidget);
  });

  testWidgets('about page: checking, then tapping installs in the app', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(app(const AboutPage(), b, extra: [
      releaseFetcherProvider.overrideWithValue((_) async => _release),
    ]));
    await settle(t);
    await t.tap(find.text('Check for updates'));
    await settle(t);
    expect(find.text('Version 9.0.0 is available · tap to install'), findsOneWidget);
    // The tap starts the in-app install (this fake release has no app file, so it says so here).
await t.runAsync(() async {      await t.tap(find.text('Check for updates'));      await Future<void>.delayed(const Duration(milliseconds: 800));    });    await settle(t);
    expect(find.textContaining('no app file'), findsOneWidget);
  });

  testWidgets('automatic check always asks GitHub fresh and shows the card on Profile', (t) async {
    tall(t);
    var fetches = 0;
    final b = FakeBackend()..settings['update_repo'] = '"o/r"';
    final extra = <Override>[
      releaseFetcherProvider.overrideWithValue((_) async {
        fetches++;
        return _release;
      }),
    ];
    await t.pumpWidget(app(const ProfilePage(), b, extra: extra));
    await settle(t);
    expect(find.byKey(const Key('updateCard')), findsNothing);
    final c = ProviderScope.containerOf(t.element(find.byType(ProfilePage)));
    await c.read(updateProvider.notifier).autoCheck();
    await settle(t);
    expect(fetches, 1);
    expect(find.byKey(const Key('updateCard')), findsOneWidget);
    expect(find.text('Update available · v9.0.0'), findsOneWidget);

    // A second start asks again (no 24 hour reuse).
    final c2 = ProviderContainer(overrides: [
      youBackendProvider.overrideWithValue(b),
      releaseFetcherProvider.overrideWithValue((_) async {
        fetches++;
        return _release;
      }),
    ]);
    addTearDown(c2.dispose);
    await c2.read(updateProvider.notifier).autoCheck();
    expect(fetches, 2);
    expect(c2.read(updateProvider), isNotNull);
  });

  testWidgets('automatic check is silent on errors and with no repo', (t) async {
    final b = FakeBackend();
    final c = ProviderContainer(overrides: [
      youBackendProvider.overrideWithValue(b),
      releaseFetcherProvider.overrideWithValue((_) async => throw const SocketException('x')),
    ]);
    addTearDown(c.dispose);
    await c.read(updateProvider.notifier).autoCheck();
    expect(c.read(updateProvider), isNull);
    b.settings['update_repo'] = '"o/r"';
    await c.read(updateProvider.notifier).autoCheck();
    expect(c.read(updateProvider), isNull);
  });

  group('update check at start (no ladder)', () {
    String rel(String tag) => '{"tag_name":"$tag","html_url":"https://example.test/r","body":"n","assets":[]}';
    ProviderContainer box(FakeBackend b, String running, ReleaseFetcher f) {
      final c = ProviderContainer(overrides: [
        youBackendProvider.overrideWithValue(b),
        runningVersionProvider.overrideWith((ref) async => running),
        releaseFetcherProvider.overrideWithValue(f),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    test('two versions behind is offered the newest straight away', () async {
      final b = FakeBackend();
      final c = box(b, '0.1.0', (_) async => rel('v0.3.0'));
      await c.read(updateProvider.notifier).autoCheck();
      expect((c.read(updateProvider) as UpdateAvailable).version, '0.3.0');
    });

    test('a check made a minute ago does not stop a fresh ask', () async {
      final b = FakeBackend()..settings['update_last_check'] = '${DateTime.now().millisecondsSinceEpoch}';
      var fetches = 0;
      var tag = 'v0.2.0';
      final c = box(b, '0.1.0', (_) async {
        fetches++;
        return rel(tag);
      });
      await c.read(updateProvider.notifier).autoCheck();
      tag = 'v0.3.0';
      await c.read(updateProvider.notifier).autoCheck();
      expect(fetches, 2);
      expect((c.read(updateProvider) as UpdateAvailable).version, '0.3.0');
    });

    test('offline falls back to the saved answer, only if still newer', () async {
      final b = FakeBackend();
      final online = box(b, '0.1.0', (_) async => rel('v0.3.0'));
      await online.read(updateProvider.notifier).autoCheck();
      expect(b.settings['update_found'], isNot('""'));
      final off = box(b, '0.1.0', (_) async => throw const SocketException('x'));
      await off.read(updateProvider.notifier).autoCheck();
      expect((off.read(updateProvider) as UpdateAvailable).version, '0.3.0');
      // A non-connection failure shows nothing.
      final odd = box(b, '0.1.0', (_) async => '<html>');
      await odd.read(updateProvider.notifier).autoCheck();
      expect(odd.read(updateProvider), isNull);
    });

    test('the saved answer and "Not now" are cleared once the version goes up', () async {
      final b = FakeBackend();
      final old = box(b, '0.1.0', (_) async => rel('v0.3.0'));
      await old.read(updateProvider.notifier).autoCheck();
      await old.read(updateDismissedProvider.future);
      await old.read(updateDismissedProvider.notifier).dismiss('0.3.0');
      expect(b.settings['update_dismissed'], '"0.3.0"');
      // The app is now 0.3.0, and there is no connection.
      final now = box(b, '0.3.0', (_) async => throw const SocketException('x'));
      await now.read(updateDismissedProvider.future);
      await now.read(updateProvider.notifier).autoCheck();
      expect(now.read(updateProvider), isNull);
      expect(b.settings['update_found'], '""');
      expect(b.settings['update_dismissed'], '""');
    });

    test('no update path opens a link', () async {
      final b = FakeBackend();
      final c = box(b, '0.1.0', (_) async => rel('v0.3.0'));
      await c.read(updateProvider.notifier).autoCheck();
      await c.read(updateProvider.notifier).check();
      await c.read(updateInstallProvider.notifier).start();
      // The update files must not reach for a browser or a link at all.
      for (final f in [
        for (final n in ["update_providers", "update_install", "update_card", "about_section"]) "lib/ui/mobile/you/$n.dart",
        for (final n in ["update_check", "apk_download", "apk_installer"]) "lib/diagnostics/$n.dart",
      ]) {
        final src = File(f).readAsStringSync();
        expect(src, isNot(contains("url_launcher")), reason: f);
        expect(src, isNot(contains("launchUrl")), reason: f);
        expect(src, isNot(contains("urlOpener")), reason: f);
        expect(src, isNot(contains("htmlUrl)")), reason: "$f must not open the release page");
      }
      expect(c.read(updateInstallProvider), isA<InstallFailed>());
    });

    test('before downloading, a newer release than the card is picked up', () async {
      final b = FakeBackend();
      var tag = 'v0.2.0';
      final c = box(b, '0.1.0', (_) async => rel(tag));
      await c.read(updateProvider.notifier).autoCheck();
      expect((c.read(updateProvider) as UpdateAvailable).version, '0.2.0');
      tag = 'v0.3.0';
      await c.read(updateInstallProvider.notifier).start();
      expect((c.read(updateProvider) as UpdateAvailable).version, '0.3.0');
    });

    test('before downloading, an app that is already up to date stops calmly', () async {
      final b = FakeBackend();
      var tag = 'v0.3.0';
      final c = box(b, '0.1.0', (_) async => rel(tag));
      await c.read(updateProvider.notifier).autoCheck();
      tag = 'v0.1.0';
      await c.read(updateInstallProvider.notifier).start();
      expect(c.read(updateProvider), isA<UpdateUpToDate>());
      expect(c.read(updateInstallProvider), isA<InstallIdle>());
    });

    test('before downloading, no connection carries on with the card\'s release', () async {
      final b = FakeBackend();
      var down = false;
      final c = box(b, '0.1.0', (_) async {
        if (down) throw const SocketException('x');
        return rel('v0.3.0');
      });
      await c.read(updateProvider.notifier).autoCheck();
      down = true;
      await c.read(updateInstallProvider.notifier).start();
      expect((c.read(updateProvider) as UpdateAvailable).version, '0.3.0');
      // The release in this test has no app file: that is the only reason it stops.
      expect((c.read(updateInstallProvider) as InstallFailed).message, contains('no app file'));
    });
  });

  testWidgets('profile shows a Private session pill only when it is on', (t) async {
    tall(t);
    await t.pumpWidget(app(const ProfilePage(), FakeBackend()));
    await settle(t);
    expect(find.byKey(const Key('privatePill')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(app(const ProfilePage(), FakeBackend(), priv: true));
    await settle(t);
    expect(find.byKey(const Key('privatePill')), findsOneWidget);
    expect(find.text('Private session'), findsOneWidget);
  });
}
