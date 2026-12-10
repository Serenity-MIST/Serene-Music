import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/audio_filter_guard.dart';
import 'package:serene_music/core/player/player_math.dart';

void main() {
  group('isAudioFilterError', () {
    test('matches the real phone message and its relatives', () {
      expect(isAudioFilterError('Audio filter initialized failed!'), isTrue);
      expect(isAudioFilterError('audio filter initialized failed'), isTrue);
      expect(isAudioFilterError('Error reinitializing filters!'), isTrue);
      expect(isAudioFilterError('Failed to create filter lavfi'), isTrue);
      expect(isAudioFilterError('Error initializing filter pan'), isTrue);
    });

    test('does not match stream errors', () {
      expect(isAudioFilterError('Failed to open https://cdn.example.com/a.mp3.'), isFalse);
      expect(isAudioFilterError('HTTP error 403 Forbidden'), isFalse);
      expect(isAudioFilterError('Connection refused'), isFalse);
      expect(isAudioFilterError('Can not open external file /x/a.lrc.'), isFalse);
      expect(isAudioFilterError(''), isFalse);
    });
  });

  group('UnsupportedFilters', () {
    const pan = 'lavfi=[pan=stereo|c0=0.500*(c0)|c1=c1]';
    const trim = 'lavfi=[silenceremove=start_periods=1:start_duration=0.1:start_threshold=-50dB]';

    test('a failed chain marks every part; strip removes them', () {
      final u = UnsupportedFilters();
      expect(u.isEmpty, isTrue);
      expect(u.strip('$pan,$trim'), '$pan,$trim');
      u.mark('$pan,$trim');
      expect(u.isEmpty, isFalse);
      expect(u.isUnsupported(pan), isTrue);
      expect(u.strip('$pan,$trim'), '');
      expect(u.strip(trim), '');
    });

    test('never re-set: later wanted strings lose the marked parts only', () {
      final u = UnsupportedFilters()..mark(pan);
      expect(u.strip('$pan,$trim'), trim);
      expect(u.strip(pan), '');
      expect(u.strip(''), '');
    });

    test('through an AfTracker nothing marked is set again', () {
      final u = UnsupportedFilters();
      final t = AfTracker();
      const wanted = '$pan,$trim';
      expect(t.change(u.strip(wanted)), wanted);
      u.mark(t.applied!); // mpv refused it
      t.force('');
      expect(t.change(u.strip(wanted)), isNull, reason: 'wanted again, stripped to empty, mpv already has empty');
    });
  });

  group('FilterReopenGuard', () {
    test('one reopen per song, then log only', () {
      final g = FilterReopenGuard();
      expect(g.shouldReopen('a'), isTrue);
      expect(g.shouldReopen('a'), isFalse, reason: 'second filter error for the same song: no loop');
      expect(g.shouldReopen('a'), isFalse);
    });

    test('a new song opened gets its own reopen', () {
      final g = FilterReopenGuard();
      expect(g.shouldReopen('a'), isTrue);
      g.reset();
      expect(g.shouldReopen('a'), isTrue);
      g.reset();
      expect(g.shouldReopen('b'), isTrue);
    });
  });

  group('mono', () {
    test('audio-channels: mono on, mpv default off', () {
      expect(audioChannelsFor(mono: true), 'mono');
      expect(audioChannelsFor(mono: false), 'auto-safe');
    });

    test('saved skip_silence and balance are ignored: no af, mono decides the channels', () {
      for (final mono in [true, false]) {
        final plan = planAudioOutput(mono: mono, balance: 0.3, skipSilence: true);
        expect(plan.af, '');
        expect(plan.channels, mono ? 'mono' : 'auto-safe');
      }
    });

    test('mono alone emits no filter either', () {
      expect(planAudioOutput(mono: true).af, '');
      expect(planAudioOutput(mono: false).af, '');
    });
  });
}
