import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/app_log.dart';
import 'package:serene_music/diagnostics/device_events.dart';
import 'package:serene_music/diagnostics/crash_log.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late FlutterExceptionHandler? savedFlutter;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('serene_applog');
    savedFlutter = FlutterError.onError;
    // The test framework's own handler would fail the test on a reported error.
    FlutterError.onError = (_) {};
  });
  tearDown(() async {
    await AppLog.resetForTests();
    FlutterError.onError = savedFlutter;
    dir.deleteSync(recursive: true);
  });

  File logFile() => File('${dir.path}/$appLogFileName');
  Future<String> text() async {
    await AppLog.flush();
    return logFile().readAsString();
  }

  group('redact', () {
    final jwt = 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcDEF123_-xyz';
    final table = <String, String>{
      'jwt $jwt end': 'jwt [redacted] end',
      'Authorization: Bearer abc.def-123 ok': 'Authorization: Bearer [redacted] ok',
      'Cookie: sid=abc123; other=1': 'Cookie: [redacted]',
      'Set-Cookie: sid=abc123; HttpOnly': 'Set-Cookie: [redacted]',
      'GET https://api.example.com/v1/songs?id=1&token=abc#frag done':
          'GET https://api.example.com/v1/songs?… done',
      'link serene://auth#access_token=abc': 'link serene://auth?…',
      'url https://example.com/a/b.mp3 ok': 'url https://example.com/a/b.mp3 ok',
      '{"access_token":"abc","name":"x"}': '{"access_token":"[redacted]","name":"x"}',
      '{"key": "abc"}': '{"key": "[redacted]"}',
      'refresh_token=abc&x=1': 'refresh_token=[redacted]&x=1',
      'apikey: abc123': 'apikey: [redacted]',
      'password=hunter2 next': 'password=[redacted] next',
      'secret=s3 x': 'secret=[redacted] x',
      'api_key=zzz': 'api_key=[redacted]',
      'mail me at jane.doe+x@example.co.uk now': 'mail me at [email] now',
      'hash ${'a1b2c3d4' * 4} end': 'hash [redacted] end',
      'blob ${'AbCd1234' * 5} end': 'blob [redacted] end',
      'sb_publishable_AbC123xyz_foo': '[redacted]',
    };
    for (final e in table.entries) {
      test(e.key, () => expect(AppLog.redact(e.key), e.value));
    }

    test('normal lines are untouched', () {
      const lines = [
        '[player] state playing track=yt:dQw4w9WgXcQ pos=1200ms',
        'Song: Never Gonna Give You Up - Rick Astley (Remastered)',
        'id 123e4567-e89b-12d3-a456-426614174000 ready',
        'path /storage/emulated/0/Android/data/music.serene.app/files/downloads/x',
        'ensure_something_really_long_function_name_here ran',
        'monkey=3 hotkey=4 token: none',
      ];
      for (final l in lines) {
        expect(AppLog.redact(l), l);
      }
    });
  });

  test('lines are written with the core timestamp format', () async {
    await AppLog.start(dir: dir);
    AppLog.line('boot', 'step=main ms=5 email a@b.com');
    final lines = (await text()).trimRight().split('\n');
    // The day comes first, so lines from different days can be told apart.
    expect(lines.first, matches(RegExp(r'^\d\d:\d\d:\d\d\.\d{3} \[day\] \d{4}-\d\d-\d\d$')));
    expect(lines[1], matches(RegExp(r'^\d\d:\d\d:\d\d\.\d{3} \[app\] log started$')));
    expect(lines.last, matches(RegExp(r'^\d\d:\d\d:\d\d\.\d{3} \[boot\] step=main ms=5 email \[email\]$')));
  });

  test('start twice is harmless', () async {
    await AppLog.start(dir: dir);
    await AppLog.start(dir: dir);
    expect('log started'.allMatches(await text()).length, 1);
  });

  test('batching: lines wait for the timer or flush, then all land', () async {
    await AppLog.start(dir: dir);
    await AppLog.flush();
    final before = logFile().lengthSync();
    for (var i = 0; i < 50; i++) {
      AppLog.line('t', 'line $i');
    }
    expect(logFile().lengthSync(), before);
    final t = await text();
    for (var i = 0; i < 50; i++) {
      expect(t, contains('[t] line $i\n'));
    }
  });

  test('the timer writes without an explicit flush', () async {
    await AppLog.start(dir: dir);
    AppLog.line('t', 'by timer');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(logFile().readAsStringSync(), contains('by timer'));
  });

  test('rotation at the cap keeps one old file', () async {
    AppLog.maxBytes = 300;
    await AppLog.start(dir: dir);
    for (var round = 0; round < 3; round++) {
      for (var i = 0; i < 10; i++) {
        AppLog.line('t', 'round $round line $i ${'x' * 20}');
      }
      await AppLog.flush();
    }
    final old = File('${logFile().path}.1');
    expect(old.existsSync(), isTrue);
    expect(old.readAsStringSync(), contains('round 1'));
    final cur = logFile().readAsStringSync();
    expect(cur, contains('round 2'));
    expect(cur, isNot(contains('round 0')));
    expect(File('${logFile().path}.2').existsSync(), isFalse);
  });

  test('debugPrint is captured and still printed', () async {
    final seen = <String>[];
    final orig = debugPrint;
    debugPrint = (String? m, {int? wrapWidth}) => seen.add(m ?? '');
    try {
      await AppLog.start(dir: dir);
      debugPrint('hello from debugPrint token=abc');
      expect(seen, ['hello from debugPrint token=abc']);
      expect(await text(), contains('[dart] hello from debugPrint token=[redacted]'));
    } finally {
      await AppLog.resetForTests();
      debugPrint = orig;
    }
  });

  group('"[app] " echo of a captured line', () {
    late DebugPrintCallback orig;
    setUp(() {
      orig = debugPrint;
      debugPrint = (String? m, {int? wrapWidth}) {};
    });
    tearDown(() async {
      await AppLog.resetForTests();
      debugPrint = orig;
    });

    test('is written once; new and late "[app]" lines still land', () async {
      var now = DateTime(2026, 12, 9, 12);
      AppLog.clock = () => now;
      await AppLog.start(dir: dir);
      debugPrint('[boot] step=main ms=5');
      debugPrint('[app] [boot] step=main ms=5');
      debugPrint('[app] sign-in link received');
      now = now.add(const Duration(seconds: 3));
      debugPrint('[app] [boot] step=main ms=5');
      final t = await text();
      expect('[dart] [boot] step=main ms=5'.allMatches(t).length, 1);
      expect('[dart] [app] [boot] step=main ms=5'.allMatches(t).length, 1);
      expect(t, contains('[dart] [app] sign-in link received'));
    });
  });

  test('the zone print hook logs print once, not twice after debugPrint', () async {
    await AppLog.start(dir: dir);
    final zone = Zone.current.fork(specification: appLogZoneSpec);
    zone.run(() {
      // ignore: avoid_print
      print('plain print line');
      debugPrint('via debugprint');
    });
    final t = await text();
    expect('plain print line'.allMatches(t).length, 1);
    expect('via debugprint'.allMatches(t).length, 1);
  });

  test('FlutterError is written with its stack and chains the old handler', () async {
    var chained = 0;
    FlutterError.onError = (_) => chained++;
    await AppLog.start(dir: dir);
    FlutterError.onError!(FlutterErrorDetails(
      exception: StateError('boom flutter'),
      stack: StackTrace.fromString('#0 widget (package:x/y.dart:1:1)'),
    ));
    final t = await text();
    expect(t, contains('[flutter-error] Bad state: boom flutter'));
    expect(t, contains('#0 widget (package:x/y.dart:1:1)'));
    expect(chained, 1);
  });

  test('PlatformDispatcher errors are written with their stack', () async {
    await AppLog.start(dir: dir);
    final handled = PlatformDispatcher.instance.onError!(
      ArgumentError('boom platform'),
      StackTrace.fromString('#0 main (package:x/main.dart:2:2)'),
    );
    expect(handled, isFalse);
    final t = await text();
    expect(t, contains('[platform-error] Invalid argument(s): boom platform'));
    expect(t, contains('#0 main (package:x/main.dart:2:2)'));
  });

  test('crash log entries also land in the app log, once', () async {
    await AppLog.start(dir: dir);
    final crashDir = Directory('${dir.path}/crash');
    final crash = CrashLog(crashDir, version: '1');
    final err = StateError('crashy');
    await crash.record(err, StackTrace.fromString('#0 here'));
    await crash.record(err, StackTrace.fromString('#0 here'));
    final t = await text();
    expect(t, contains('[crash] Bad state: crashy'));
    expect('crashy'.allMatches(t).length, 1);
    expect((await crash.read()).length, 2);
  });

  test('route observer writes push, pop and replace', () async {
    await AppLog.start(dir: dir);
    final o = AppLogRouteObserver();
    Route<void> r(String? n) => MaterialPageRoute<void>(
      settings: RouteSettings(name: n),
      builder: (_) => const SizedBox(),
    );
    final home = r('/home');
    final album = r('/album');
    o.didPush(home, null);
    o.didPush(album, home);
    o.didReplace(newRoute: r('/search'), oldRoute: album);
    o.didPop(home, null);
    o.didPush(r(null), null);
    final t = await text();
    expect(t, contains('[nav] route push /home'));
    expect(t, contains('route push /album'));
    expect(t, contains('route replace /search (was /album)'));
    expect(t, contains('route pop /home'));
    expect(t, contains('route push MaterialPageRoute<void>'));
  });

  test('a write failure neither throws nor loops', () async {
    final blocker = File('${dir.path}/blocker')..writeAsStringSync('x');
    await AppLog.start(dir: Directory('${blocker.path}/sub'));
    AppLog.line('t', 'cannot land');
    await AppLog.flush();
    AppLog.line('t', 'again');
    await AppLog.flush();
    expect(AppLog.writeFailures, greaterThanOrEqualTo(2));
  });

  test('line before start is kept and written once the file is open', () async {
    AppLog.line('early', 'before start');
    await AppLog.start(dir: dir);
    expect(await text(), contains('[early] before start'));
  });

  test('a player line is written at once, and flushNow writes before it returns', () async {
    await AppLog.start(dir: dir);
    await AppLog.flush();
    AppLog.line('dart', '[app] [player] pause at 3 s');
    await Future<void>.delayed(const Duration(milliseconds: 60)); // less than a batch
    expect(await text(), contains('pause at 3 s'));
    AppLog.line('app', 'the last words');
    AppLog.flushNow();
    expect(File('${dir.path}/app-log.txt').readAsStringSync(), contains('the last words'));
  });

  test('a start inside the same process is told from a fresh one', () {
    String stat(int pid, int began) => '$pid (serene (x) y) S ${List.filled(18, '0').join(' ')} $began 5 6';
    final (first, kept) = sameProcessNote(stat(41, 900), '');
    expect(first, isNull);
    final (again, kept2) = sameProcessNote(stat(41, 900), kept);
    expect(again, contains('start 2 in the same process'));
    expect(sameProcessNote(stat(41, 900), kept2).$1, contains('start 3'));
    expect(sameProcessNote(stat(41, 7000), kept2).$1, isNull, reason: 'the number was used again by a new process');
  });

  test("the person's name in a Windows path is hidden", () {
    expect(AppLog.redact(r"path = 'C:\Users\Sam Smith\AppData\a.jpg'"), r"path = 'C:\Users\[me]\AppData\a.jpg'");
  });
}
