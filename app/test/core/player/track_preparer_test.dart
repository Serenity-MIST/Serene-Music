import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/track_preparer.dart';

void main() {
  late DateTime clock;
  late List<String> called;
  late List<String> logs;
  late Map<String, Completer<void>> gates;
  String? current;
  String? preloaded;

  TrackPreparer make({PrepareCall? call}) => TrackPreparer(
    call: call ??
        (id) {
          called.add(id);
          return (gates[id] ??= Completer<void>()).future;
        },
    currentId: () => current,
    preloadedId: () => preloaded,
    now: () => clock,
    log: logs.add,
  );

  setUp(() {
    clock = DateTime(2026, 12, 9, 12);
    called = [];
    logs = [];
    gates = {};
    current = null;
    preloaded = null;
  });

  test('prepares a song that is not playing', () {
    final p = make();
    expect(p.prepare('x'), isTrue);
    expect(called, ['x']);
  });

  test('skips the song playing now', () {
    current = 'x';
    final p = make();
    expect(p.prepare('x'), isFalse);
    expect(called, isEmpty);
  });

  test('skips the preloaded song (already ready)', () {
    preloaded = 'x';
    final p = make();
    expect(p.prepare('x'), isTrue);
    expect(called, isEmpty);
  });

  test('the same song within 30 s is not asked again; after 30 s it is', () async {
    final p = make();
    p.prepare('x');
    gates['x']!.complete();
    await Future<void>.delayed(Duration.zero);
    clock = clock.add(const Duration(seconds: 29));
    p.prepare('x');
    expect(called, ['x']);
    clock = clock.add(const Duration(seconds: 2));
    p.prepare('x');
    expect(called, ['x', 'x']);
  });

  test('one at a time, the latest wins, older waiting ones are dropped', () async {
    final p = make();
    p.prepare('a'); // runs
    p.prepare('b'); // waits
    p.prepare('c'); // replaces b
    expect(called, ['a']);
    gates['a']!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(called, ['a', 'c']);
    gates['c']!.complete();
    await Future<void>.delayed(Duration.zero);
    expect(called, ['a', 'c'], reason: 'b was dropped');
  });

  test('errors are swallowed and logged with the [prepare] prefix', () async {
    final p = make(call: (id) async => throw StateError('offline'));
    p.prepare('x');
    await Future<void>.delayed(Duration.zero);
    expect(logs.single, startsWith('[prepare]'));
    expect(logs.single, contains('offline'));
    // A failed song may be tried again at once.
    p.prepare('x');
    await Future<void>.delayed(Duration.zero);
    expect(logs.length, 2);
  });

  test('a call that throws at once (not async) is also swallowed', () async {
    final p = make(call: (id) => throw StateError('sync'));
    p.prepare('x');
    await Future<void>.delayed(Duration.zero);
    expect(logs.single, startsWith('[prepare]'));
  });

  group('TapClock', () {
    test('touch then sound gives the gap and the prepared flag, once', () {
      final p = make();
      p.touch('x');
      clock = clock.add(const Duration(milliseconds: 420));
      final r = p.taps.sound('x')!;
      expect(r.ms, 420);
      expect(r.prepared, isTrue);
      expect(TapClock.line(r), '[player] tap to sound 420 ms (prepared early: yes)');
      expect(p.taps.sound('x'), isNull);
    });

    test('the current song is not prepared early', () {
      current = 'x';
      final p = make();
      p.touch('x');
      clock = clock.add(const Duration(milliseconds: 100));
      final r = p.taps.sound('x')!;
      expect(TapClock.line(r), endsWith('(prepared early: no)'));
    });

    test('a touch that never led to a song is forgotten', () {
      final p = make();
      p.touch('x');
      clock = clock.add(const Duration(minutes: 1));
      expect(p.taps.sound('x'), isNull);
    });
  });
}
