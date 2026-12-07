import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_math.dart';

void main() {
  group('normalisationGain', () {
    test('1.0 when off or unknown', () {
      expect(normalisationGain(lufs: -20, enabled: false), 1.0);
      expect(normalisationGain(lufs: null, enabled: true), 1.0);
      expect(normalisationGain(lufs: double.nan, enabled: true), 1.0);
    });
    test('quiet song is raised, loud song lowered', () {
      expect(
        normalisationGain(lufs: -17, enabled: true),
        closeTo(math.pow(10, 3 / 20), 1e-9),
      );
      expect(
        normalisationGain(lufs: -11, enabled: true),
        closeTo(math.pow(10, -3 / 20), 1e-9),
      );
      expect(normalisationGain(lufs: -14, enabled: true), closeTo(1.0, 1e-9));
    });
    test('clamped to -12..+6 dB', () {
      expect(
        normalisationGain(lufs: -40, enabled: true),
        closeTo(math.pow(10, 6 / 20), 1e-9),
      );
      expect(
        normalisationGain(lufs: 0, enabled: true),
        closeTo(math.pow(10, -12 / 20), 1e-9),
      );
    });
  });

  group('computeVolume', () {
    test('multiplies the three factors', () {
      expect(
        computeVolume(userVolume: 0.8, normGain: 0.5, fadeFactor: 0.5),
        closeTo(0.2, 1e-9),
      );
    });
    test('never above 1 or below 0', () {
      expect(computeVolume(userVolume: 1, normGain: 2), 1.0);
      expect(computeVolume(userVolume: -1), 0.0);
      expect(computeVolume(userVolume: 2), 1.0);
    });
    test('fade factor 0 is silent', () {
      expect(computeVolume(userVolume: 1, fadeFactor: 0), 0.0);
    });
  });

  group('sleepFadeFactor', () {
    test('goes from 1 to 0 across the window', () {
      expect(sleepFadeFactor(remainingMs: 10000, windowMs: 10000), 1.0);
      expect(sleepFadeFactor(remainingMs: 5000, windowMs: 10000), 0.5);
      expect(sleepFadeFactor(remainingMs: 0, windowMs: 10000), 0.0);
    });
    test('clamps and handles a zero window', () {
      expect(sleepFadeFactor(remainingMs: 20000, windowMs: 10000), 1.0);
      expect(sleepFadeFactor(remainingMs: -5, windowMs: 10000), 0.0);
      expect(sleepFadeFactor(remainingMs: 0, windowMs: 0), 0.0);
      expect(sleepFadeFactor(remainingMs: 100, windowMs: 0), 1.0);
    });
  });

  group('buildAudioFilter', () {
    test('empty when neither is set', () {
      expect(buildAudioFilter(mono: false, balance: 0), '');
      expect(buildAudioFilter(mono: false, balance: 0.001), '');
    });
    test('mono', () {
      expect(
        buildAudioFilter(mono: true, balance: 0),
        'lavfi=[pan=stereo|c0=0.5*c0+0.5*c1|c1=0.5*c0+0.5*c1]',
      );
    });
    test('balance right lowers the left side', () {
      expect(
        buildAudioFilter(mono: false, balance: 0.5),
        'lavfi=[pan=stereo|c0=0.500*(c0)|c1=c1]',
      );
    });
    test('balance left lowers the right side', () {
      expect(
        buildAudioFilter(mono: false, balance: -0.25),
        'lavfi=[pan=stereo|c0=c0|c1=0.750*(c1)]',
      );
    });
    test('mono and balance together', () {
      expect(
        buildAudioFilter(mono: true, balance: 1),
        'lavfi=[pan=stereo|c0=0.000*(0.5*c0+0.5*c1)|c1=0.5*c0+0.5*c1]',
      );
    });
  });

  group('GaplessBook', () {
    test('preload adds after current and replaces an older one', () {
      final b = GaplessBook()..reset('a');
      var plan = b.planPreload('b');
      expect(plan.add, isTrue);
      expect(plan.removeIndices, isEmpty);
      expect(b.preloadedId, 'b');

      plan = b.planPreload('b'); // same again: nothing to do
      expect(plan.add, isFalse);

      plan = b.planPreload('c');
      expect(plan.removeIndices, [1]);
      expect(plan.add, isTrue);
      expect(b.preloadedId, 'c');
      expect(b.length, 2);
    });

    test('force replaces the same preloaded song', () {
      final b = GaplessBook()..reset('a');
      b.planPreload('b');
      final plan = b.planPreload('b', force: true);
      expect(plan.removeIndices, [1]);
      expect(plan.add, isTrue);
    });

    test('preload with nothing loaded does nothing', () {
      expect(GaplessBook().planPreload('x').add, isFalse);
    });

    test('automatic advance reports the old song and swallows the echo', () {
      final b = GaplessBook()..reset('a');
      b.planPreload('b');
      final adv = b.onIndexChanged(1);
      expect(adv?.endedTrackId, 'a');
      expect(adv?.newTrackId, 'b');
      expect(b.currentId, 'b');
      expect(b.preloadedId, isNull);

      expect(b.consumeAdvanceEcho('x'), isFalse); // different track: reload
      expect(b.consumeAdvanceEcho('b'), isTrue); // echo: don't reload
      expect(b.consumeAdvanceEcho('b'), isFalse); // only once
    });

    test('no advance when the index does not move or is unexpected', () {
      final b = GaplessBook()..reset('a');
      expect(b.onIndexChanged(0), isNull);
      expect(b.onIndexChanged(5), isNull);
      expect(b.currentId, 'a');
    });

    test('a fresh reset clears a stale echo', () {
      final b = GaplessBook()..reset('a');
      b.planPreload('b');
      b.onIndexChanged(1);
      b.reset('b');
      expect(b.consumeAdvanceEcho('b'), isFalse);
    });

    test('can preload again after an advance', () {
      final b = GaplessBook()..reset('a');
      b.planPreload('b');
      b.onIndexChanged(1);
      final plan = b.planPreload('c');
      expect(plan.removeIndices, isEmpty);
      expect(plan.add, isTrue);
      expect(b.preloadedId, 'c');
    });
  });
}
