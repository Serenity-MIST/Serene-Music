/// Tap to sound with fakes, on a fake clock (numbers are fake-clock numbers,
/// not phone numbers). The core's resolve takes 800 ms; opening the sound
/// after the stream is known takes 100 ms. The finger is down 150 ms before
/// the tap is finished.
library;

import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/track_preparer.dart';

/// A tiny model of the core: `prepare` and `play` both resolve a stream
/// (800 ms) unless it is already resolved or being resolved.
class _FakeCore {
  _FakeCore(this.resolveTime);
  final Duration resolveTime;
  final Map<String, Future<void>> _streams = {};
  int resolves = 0;

  Future<void> _resolve(String id) => _streams.putIfAbsent(id, () {
    resolves++;
    return Future<void>.delayed(resolveTime);
  });

  Future<void> prepare(String id) => _resolve(id);

  /// Tap finished: the core plays [id], then the sound opens 100 ms later.
  Future<void> play(String id, void Function() sound) async {
    await _resolve(id);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    sound();
  }
}

void main() {
  const resolve = Duration(milliseconds: 800);
  const press = Duration(milliseconds: 150);

  /// One tap. Returns the logged line's numbers.
  ({int ms, bool prepared}) tap({required bool withPrepare}) {
    late ({int ms, bool prepared}) result;
    fakeAsync((fa) {
      final start = DateTime(2026, 12, 9);
      DateTime now() => start.add(fa.elapsed);
      final core = _FakeCore(resolve);
      final prep = TrackPreparer(
        call: core.prepare,
        currentId: () => null,
        preloadedId: () => null,
        now: now,
        log: (_) {},
      );
      // Finger down.
      if (withPrepare) {
        prep.touch('song');
      } else {
        prep.taps.note('song', prepared: false); // only the touch time
      }
      fa.elapse(press);
      // Finger up: the tap plays the song.
      ({int ms, bool prepared})? got;
      unawaited(core.play('song', () => got = prep.taps.sound('song')));
      fa.elapse(const Duration(seconds: 3));
      expect(got, isNotNull);
      result = got!;
      expect(core.resolves, 1, reason: 'the stream is found once either way');
    });
    return result;
  }

  test('without prepare, tap to sound is about the resolve time (plus the press and the open)', () {
    final r = tap(withPrepare: false);
    // 150 press + 800 resolve + 100 open
    expect(r.ms, 1050);
    expect(r.prepared, isFalse);
    // ignore: avoid_print
    print('fake clock, no prepare: ${TapClock.line(r)}');
  });

  test('with prepare on touch-down 150 ms early, the wait is 150 ms shorter', () {
    final r = tap(withPrepare: true);
    // The resolve started at touch-down, so it ends at 800 (not 150 + 800):
    // 800 resolve + 100 open
    expect(r.ms, 900);
    expect(r.prepared, isTrue);
    // ignore: avoid_print
    print('fake clock, prepare on touch: ${TapClock.line(r)}');
  });

  test('prepare saves exactly the head start it was given', () {
    final before = tap(withPrepare: false).ms;
    final after = tap(withPrepare: true).ms;
    expect(before - after, press.inMilliseconds);
  });
}
