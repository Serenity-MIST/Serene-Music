import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_math.dart';

void main() {
  group('normaliseModeFor', () {
    test('lufs known: gain only', () {
      expect(normaliseModeFor(enabled: true, lufs: -9.0), NormaliseMode.gain);
    });
    test('no lufs: nothing is done (no filter)', () {
      expect(normaliseModeFor(enabled: true, lufs: null), NormaliseMode.guess);
      expect(normaliseModeFor(enabled: true, lufs: double.nan), NormaliseMode.guess);
      expect(normaliseModeFor(enabled: true, lufs: double.infinity), NormaliseMode.guess);
    });
    test('off: off', () {
      expect(normaliseModeFor(enabled: false, lufs: -9.0), NormaliseMode.off);
      expect(normaliseModeFor(enabled: false, lufs: null), NormaliseMode.off);
    });
    test('gain mode changes the gain; none and off leave it at 1', () {
      expect(normalisationGain(lufs: -9.0, enabled: true), lessThan(1.0));
      expect(normalisationGain(lufs: null, enabled: true), lessThan(1.0));
      expect(normalisationGain(lufs: -9.0, enabled: false), 1.0);
    });
  });

  group('log line', () {
    test('exact shapes', () {
      expect(normaliseLogLine(NormaliseMode.off, null), '[player] normalise: off');
      expect(normaliseLogLine(NormaliseMode.guess, null), '[player] normalise: no loudness yet → gain x0.63');
      expect(normaliseLogLine(NormaliseMode.gain, -9.0), '[player] normalise: lufs -9.0 → gain x0.56');
      expect(normaliseLogLine(NormaliseMode.gain, -14.2), '[player] normalise: lufs -14.2 → gain x1.02');
    });
  });

  group('AfTracker', () {
    test('af is set only when the string changes', () {
      final t = AfTracker();
      expect(t.change(''), '', reason: 'the first value is always set');
      expect(t.change(''), isNull);
      expect(t.change('some-filter'), 'some-filter');
      expect(t.applied, 'some-filter');
      expect(t.change('some-filter'), isNull);
      expect(t.change(''), '');
    });
  });
}
