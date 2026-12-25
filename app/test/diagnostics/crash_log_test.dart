import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/crash_log.dart';

void main() {
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('serene_crash'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('writes entries and reads them newest first', () async {
    final log = CrashLog(dir, version: '1.2.3');
    await log.record(StateError('first'), StackTrace.current, at: DateTime.utc(2026, 1, 1));
    await log.record('second', null, at: DateTime.utc(2026, 1, 2));
    final e = await log.read();
    expect(e.map((x) => x.error), ['second', 'Bad state: first']);
    expect(e.first.version, '1.2.3');
    expect(e.first.time, DateTime.utc(2026, 1, 2));
    expect(e.last.stack, isNotEmpty);
    expect((await log.asText()), contains('Serene 1.2.3'));
    expect((await log.exportFile())!.existsSync(), isTrue);
  });

  test('Copy and Share leave out keys and tokens, like the logs do', () async {
    final log = CrashLog(dir);
    await log.record('refused: Authorization: Bearer abc123secret', null);
    expect(await log.asText(), isNot(contains('abc123secret')));
    expect(await (await log.exportFile())!.readAsString(), isNot(contains('abc123secret')));
  });

  test('empty log reads empty and exports nothing', () async {
    final log = CrashLog(dir);
    expect(await log.read(), isEmpty);
    expect(await log.exportFile(), isNull);
  });

  test('rotates to current plus two old files and drops the oldest', () async {
    final log = CrashLog(dir, maxFileBytes: 600);
    for (var i = 0; i < 40; i++) {
      await log.record('error number $i', StackTrace.empty, at: DateTime.utc(2026, 1, 1, 0, i));
    }
    final names = dir.listSync().map((f) => f.uri.pathSegments.last).toList()..sort();
    expect(names, ['crash.1.log', 'crash.2.log', 'crash.log']);
    for (final f in dir.listSync().whereType<File>()) {
      expect(f.lengthSync(), lessThanOrEqualTo(600));
    }
    final e = await log.read();
    expect(e.first.error, 'error number 39');
    expect(e.length, lessThan(40));
    // Still in strict newest-first order across files.
    for (var i = 1; i < e.length; i++) {
      expect(e[i].time.isBefore(e[i - 1].time), isTrue);
    }
  });

  test('a huge entry is clipped and bad lines are skipped', () async {
    final log = CrashLog(dir, maxFileBytes: 1000);
    await log.record('x' * 5000, null);
    File('${dir.path}/crash.log').writeAsStringSync('not json\n', mode: FileMode.append);
    final e = await log.read();
    expect(e, hasLength(1));
    expect(e.first.error.length, lessThan(1000));
  });

  test('clear removes everything', () async {
    final log = CrashLog(dir);
    await log.record('a', null);
    await log.clear();
    expect(await log.read(), isEmpty);
  });

  test('record never throws when the folder is unusable', () async {
    final f = File('${dir.path}/blocker')..writeAsStringSync('x');
    final log = CrashLog(Directory('${f.path}/sub'));
    await log.record('a', null);
    expect(await log.read(), isEmpty);
  });
}
