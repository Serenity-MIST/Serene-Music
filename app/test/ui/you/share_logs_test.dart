import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/log_bundle.dart';
import 'package:serene_music/diagnostics/log_sender.dart';
import 'package:serene_music/ui/mobile/you/about_section.dart';
import 'package:serene_music/ui/mobile/you/settings_registry.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/core/bridge/bridge.dart' as api;

import 'fakes.dart';

class _Backend extends FakeBackend {
  _Backend() {
    plugins = [
      const api.InstalledPlugin(id: 'harbor', name: 'Harbor', version: '2.3.1', kinds: [api.PluginKind.source], provides: [], settings: [], enabled: true, repoUrl: 'https://repo.test/x?token=abc123', installedAt: 1, updatedAt: 1),
      const api.InstalledPlugin(id: 'mail', name: 'Sam sam@example.com', version: '0.1.0', kinds: [api.PluginKind.source], provides: [], settings: [], enabled: false, installedAt: 1, updatedAt: 1),
    ];
  }
}

void tall(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.5;
  addTearDown(t.view.reset);
}

Directory _tmp(String n) => Directory.systemTemp.createTempSync(n);

void main() {
  StaggerIn.enabled = false;

  group('bundle', () {
    late Directory logs, support, out;
    setUp(() {
      logs = _tmp('logs');
      support = _tmp('support');
      out = _tmp('out');
    });
    tearDown(() {
      for (final d in [logs, support, out]) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
    });

    Future<String> build({Directory? sup}) async {
      final f = await buildLogBundle(
        appVersion: '1.2.3',
        coreVersion: '0.9.9-core',
        device: 'android · Linux 5.10',
        sources: const ['Harbor 2.3.1 (harbor)', 'Sam sam@example.com 0.1.0 https://r.test/a?token=zzz'],
        logsDir: logs,
        supportDir: sup ?? support,
        outDir: out,
        now: DateTime(2026, 12, 9, 14, 5),
        flush: () async {},
        markdown: false,
      );
      expect(f.path, endsWith('serene-logs-20261209-1405.txt'));
      return f.readAsStringSync();
    }

    test('header, sources, logs in order, rotated copies first', () async {
      File('${logs.path}/core-log.txt').writeAsStringSync('core new\n');
      File('${logs.path}/core-log.1.txt').writeAsStringSync('core old\n');
      File('${logs.path}/app-log.txt').writeAsStringSync('app new\n');
      File('${logs.path}/app-log.txt.1').writeAsStringSync('app old\n');
      final t = await build();
      expect(t, contains('App version: 1.2.3'));
      expect(t, contains('Core version: 0.9.9-core'));
      expect(t, contains('Phone: android'));
      expect(t, contains('Harbor 2.3.1 (harbor)'));
      final order = ['core old', 'core new', 'app old', 'app new'].map(t.indexOf).toList();
      expect(order.every((i) => i >= 0), isTrue);
      expect([...order]..sort(), order);
      expect(t, contains('===== core-log.1.txt (from ${logs.path}) ====='));
      expect(t, contains('===== app-log.txt ('));
    });

    test('missing files say not found, missing rotated copies are left out', () async {
      final t = await build();
      expect(RegExp(r'===== core-log.txt =====\n\(not found\)').hasMatch(t), isTrue);
      expect(RegExp(r'===== app-log.txt =====\n\(not found\)').hasMatch(t), isTrue);
      expect(t, allOf(isNot(contains('.txt.1')), isNot(contains('core-log.1.txt'))));
    });

    test('core log comes from the app support folder when the logs folder has none', () async {
      File('${support.path}/core-log.txt').writeAsStringSync('core from support\n');
      File('${support.path}/core-log.1.txt').writeAsStringSync('core rotated support\n');
      final t = await build();
      expect(t, contains('===== core-log.txt (from ${support.path}) ====='));
      expect(t, contains('core from support'));
      expect(t, contains('core rotated support'));
    });

    test('the logs folder wins over the support folder', () async {
      File('${logs.path}/core-log.txt').writeAsStringSync('core in logs\n');
      File('${support.path}/core-log.txt').writeAsStringSync('core in support\n');
      final t = await build();
      expect(t, contains('core in logs'));
      expect(t, isNot(contains('core in support')));
      expect(t, contains('===== core-log.txt (from ${logs.path}) ====='));
    });

    test("Android's crash reports go in, the newest five", () async {
      for (var i = 1; i <= 7; i++) {
        File('${logs.path}/native-crash-100$i.txt').writeAsStringSync('signal: 11 (SIGSEGV) nr $i\n');
      }
      final t = await build();
      expect(t, contains('===== native-crash-1007.txt ====='));
      expect(t, contains('signal: 11 (SIGSEGV) nr 3'));
      expect(t, isNot(contains('nr 2')));
    });

    test('header values and sources are redacted', () async {
      final t = await build();
      expect(t, isNot(contains('sam@example.com')));
      expect(t, isNot(contains('token=zzz')));
      expect(t, contains('[email]'));
    });

    test('only the newest end of a big log goes in', () async {
      File('${logs.path}/app-log.txt').writeAsStringSync('${'old line\n' * 100}newest line\n');
      final f = await buildLogBundle(appVersion: '1', coreVersion: '1', sources: const [], logsDir: logs, supportDir: support, outDir: out, flush: () async {}, maxBytesPerFile: 60, markdown: false);
      final t = f.readAsStringSync();
      expect(t, contains('newest line'));
      expect(t, contains('earlier lines left out'));
      expect('old line'.allMatches(t).length, lessThan(10));
    });
  });

  group('markdown', () {
    late Directory logs, out;
    setUp(() {
      logs = _tmp('logs');
      out = _tmp('out');
    });
    tearDown(() {
      for (final d in [logs, out]) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
    });

    test("a restart inside the same process shows, with what Android's side saw", () async {
      File('${logs.path}/app-log.txt').writeAsStringSync([
        '16:26:00.000 [day] 2026-12-24',
        '16:32:29.000 [app] lifecycle detached',
        '16:33:06.000 [app] log started',
        '16:33:06.100 [app] start 2 in the same process: Android had closed the app but not its process',
      ].join('\n'));
      File('${logs.path}/phone-log.txt').writeAsStringSync([
        '16:32:29.500 [day] 2026-12-24',
        '16:32:29.500 [phone] Dart side 1a is closed, process 41 goes on',
        '16:38:08.000 [phone-error] crash in Android code on thread main',
        '    java.lang.IllegalStateException: mail me@example.com',
      ].join('\n'));
      final f = await buildLogBundle(appVersion: '1', coreVersion: '1', device: 'x', sources: const [], logsDir: logs, outDir: out, flush: () async {});
      final t = f.readAsStringSync();
      expect(t, contains('16:33:06.000: App started again inside the same process**'));
      final closed = t.indexOf('16:32:29.500 [phone] Dart side 1a is closed');
      expect(closed, greaterThan(t.indexOf('App started again')), reason: 'under the start, as what came before');
      expect(t, contains('Crash** — [phone-error] crash in Android code'));
      expect(t, isNot(contains('me@example.com')));
    });

    test('summary, closes and crashes, grouped problems and categories', () async {
      File('${logs.path}/core-log.txt').writeAsStringSync([
        '08:00:00.000  INFO serene_api::core_api: core started ms=900',
        '08:00:01.000  WARN serene_sync::rest: a remote row could not be saved table="plugins" error=x',
        '08:00:02.000  WARN serene_sync::rest: a remote row could not be saved table="plugins" error=x',
        '08:00:03.000  WARN serene_api::player: no connection: waiting, not skipping track=abc',
      ].join('\n'));
      File('${logs.path}/app-log.txt').writeAsStringSync([
        '07:59:00.000 [day] 2026-12-21',
        '07:59:00.001 [bluetooth] connected: Car stereo (bluetoothA2dp)',
        '07:59:05.000 [media-button] next',
        '07:59:06.000 [audio] another app asked us to pause for a moment (a call or voice message)',
        '07:59:59.000 [app] log started',
        '08:00:00.000 [app-exit] app was closed at 2026-12-21 07:59:30: phone low on memory, while playing in the background',
        '08:00:10.000 [flutter-error] Bad state: boom',
        '    #0      main (file:///x.dart:1)',
      ].join('\n'));
      final f = await buildLogBundle(appVersion: '1.0.4', coreVersion: '1', device: 'Samsung A33 · Android 15', sources: const ['Deezer 0.1.1'], logsDir: logs, outDir: out, now: DateTime(2026, 12, 21, 8, 1), flush: () async {});
      expect(f.path, endsWith('serene-logs-20261221-0801.md'));
      final t = f.readAsStringSync();
      expect(t, startsWith('# Serene logs'));
      expect(t, contains('| Phone | Samsung A33 · Android 15 |'));
      expect(t, contains('## At a glance'));
      expect(t, contains('## App closes and crashes'));
      expect(t, contains('**2026-12-21 07:59:59.000: App started**'));
      // What happened just before the restart is shown under it.
      expect(t, contains('2026-12-21 07:59:05.000 [media-button] next'));
      expect(t, contains('Android closed the app** — [app-exit] app was closed at 2026-12-21 07:59:30: phone low on memory'));
      expect(t, contains('Crash** — [flutter-error] Bad state: boom'));
      // The same warning twice is one row with a count of 2.
      expect(t, contains('| 2 | WARN | Sync and account |'));
      expect(t, contains('## Bluetooth and car'));
      expect(t, contains('[bluetooth] connected: Car stereo (bluetoothA2dp)'));
      expect(t, contains('## Playback'));
    });
  });

  group('row', () {
    late Directory logs, out;
    setUp(() {
      logs = _tmp('logs');
      out = _tmp('out');
      File('${logs.path}/app-log.txt').writeAsStringSync('hello app\n');
    });
    tearDown(() {
      for (final d in [logs, out]) {
        if (d.existsSync()) d.deleteSync(recursive: true);
      }
    });

    List<Override> over(Future<void> Function(File) share) => [
      shareLogFileProvider.overrideWithValue(share),
      logBundleDirProvider.overrideWithValue(() async => out),
      logsDirOverrideProvider.overrideWithValue(logs),
      logSupportDirOverrideProvider.overrideWithValue(out),
      logFlushProvider.overrideWithValue(() async {}),
      logDeviceLineProvider.overrideWithValue(() async => 'android · test'),
      appVersionProvider.overrideWithValue('1.2.3'),
    ];

    Widget page(Future<void> Function(File) share, {Future<bool> Function(File)? save}) =>
        _Over([...over(share), if (save != null) saveLogFileProvider.overrideWithValue(save)], host(const AboutPage(), _Backend()));

    testWidgets('the row is there and a tap shares one file', (t) async {
      tall(t);
      final shared = <File>[];
      await t.pumpWidget(page((f) async => shared.add(f)));
      await t.pump();
      expect(find.text('Share logs'), findsOneWidget);
      expect(find.text("Send the app's logs to report a problem"), findsOneWidget);
      await t.tap(find.byKey(const Key('shareLogsRow')));
      await drain(t, () => shared.isNotEmpty);
      expect(shared, hasLength(1));
      final text = shared.single.readAsStringSync();
      expect(text, contains('hello app'));
      expect(shared.single.path, endsWith('.md'));
      expect(text, contains('| App version | 1.2.3 |'));
      expect(text, contains('Harbor 2.3.1'));
      expect(text, contains('| Core version | 0.9.9-core |'));
    });

    testWidgets('shows a calm busy line while it works', (t) async {
      final c = Completer<void>();
      var called = false;
      await t.pumpWidget(page((f) {
        called = true;
        return c.future;
      }));
      await t.pumpWidget(page((f) => c.future));
      await t.pump();
      await t.tap(find.byKey(const Key('shareLogsRow')));
      await drain(t, () => called);
      expect(find.text('Getting logs ready…'), findsOneWidget);
      c.complete();
      await drain(t, () => find.text('Getting logs ready…').evaluate().isEmpty);
      expect(find.text('Getting logs ready…'), findsNothing);
    });

    testWidgets('Save logs keeps the file on the phone without the share sheet', (t) async {
      tall(t);
      File? saved;
      var shared = false;
      await t.pumpWidget(page((f) async => shared = true, save: (f) async {
        saved = f;
        return true;
      }));
      await t.pump();
      await t.tap(find.byKey(const Key('saveLogsRow')));
      await drain(t, () => find.text('Logs saved').evaluate().isNotEmpty);
      expect(saved?.path, contains('serene-logs-'));
      expect(shared, isFalse);
      expect(find.text('Logs saved'), findsOneWidget);
    });

    testWidgets('Send log shows the code, and Copy code copies it', (t) async {
      tall(t);
      String? sent, copied;
      t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
        return null;
      });
      addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await t.pumpWidget(_Over([
        ...over((f) async => fail('not shared')),
        logSenderProvider.overrideWithValue((f) async {
          sent = f.readAsStringSync();
          return 'K7QM-4XPA-9TRD';
        }),
      ], host(const AboutPage(), _Backend())));
      await t.pump();
      await t.tap(find.byKey(const Key('sendLogRow')));
      await drain(t, () => find.byKey(const Key('logCode')).evaluate().isNotEmpty);
      expect(sent, contains('hello app'));
      expect(find.text('K7QM-4XPA-9TRD'), findsOneWidget);
      await t.pump(const Duration(milliseconds: 600));
      await t.tap(find.text('Copy code'));
      await t.pump(const Duration(milliseconds: 600));
      expect(copied, 'K7QM-4XPA-9TRD');
    });

    testWidgets('a log that could not be sent says why, in its own words', (t) async {
      tall(t);
      await t.pumpWidget(_Over([
        ...over((f) async {}),
        logSenderProvider.overrideWithValue((f) async => throw const LogSendFailure('No connection. Check your internet and try again')),
      ], host(const AboutPage(), _Backend())));
      await t.pump();
      await t.tap(find.byKey(const Key('sendLogRow')));
      await drain(t, () => find.byType(SnackBar).evaluate().isNotEmpty);
      expect(find.text('No connection. Check your internet and try again'), findsOneWidget);
      expect(find.byKey(const Key('logCode')), findsNothing);
    });

    testWidgets('a failure shows a plain message', (t) async {
      tall(t);
      await t.pumpWidget(page((f) async => throw Exception('disk full')));
      await t.pump();
      await t.tap(find.byKey(const Key('shareLogsRow')));
      await drain(t, () => find.byType(SnackBar).evaluate().isNotEmpty);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('Getting logs ready'), findsNothing);
    });
  });

  group('search', () {
    test('finds Share logs by logs and report a problem', () {
      for (final q in ['logs', 'report a problem', 'bug', 'send logs', 'diagnostics']) {
        expect(searchSettings(q).map((e) => e.title), contains('Share logs'), reason: q);
      }
      expect(searchSettings('logs').firstWhere((e) => e.title == 'Share logs').id, shareLogsEntryId);
    });
  });
}

/// Adds [overrides] on top of a host's own scope.
class _Over extends StatelessWidget {
  const _Over(this.overrides, this.child);
  final List<Override> overrides;
  final Widget child;
  @override
  Widget build(BuildContext context) => ProviderScope(overrides: overrides, child: child);
}

/// Real file work finishes on the real clock, its continuations run on pumps: alternate them
/// until [until] holds (or a generous limit passes).
Future<void> drain(WidgetTester t, [bool Function()? until]) async {
  for (var i = 0; i < 600; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump(const Duration(milliseconds: 50));
    if (until != null && until()) break;
  }
}
