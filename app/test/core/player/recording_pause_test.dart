// ignore_for_file: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/focus_policy.dart';

void main() {
  late bool playing;
  late bool enabled;
  late List<String> did;
  RecordingPause make() => RecordingPause(
    isPlaying: () => playing,
    enabled: () => enabled,
    pause: () {
      did.add('pause');
      playing = false;
    },
    resume: () {
      did.add('resume');
      playing = true;
    },
  );
  setUp(() {
    playing = true;
    enabled = true;
    did = [];
  });

  test('a voice note pauses at once and the song carries on after it', () {
    fakeAsync((a) {
      final r = make()..onRecording(true);
      expect(did, ['pause']);
      a.elapse(const Duration(seconds: 20));
      r.onRecording(false);
      expect(did, ['pause']);
      a.elapse(const Duration(seconds: 1));
      expect(did, ['pause', 'resume']);
    });
  });

  test('a phone that opens the microphone each time music starts does not stop it for ever', () {
    fakeAsync((a) {
      final r = make();
      for (var i = 0; i < 6; i++) {
        r.onRecording(true);
        a.elapse(const Duration(milliseconds: 300));
        r.onRecording(false);
        a.elapse(const Duration(seconds: 2));
      }
      expect(did, ['pause', 'resume', 'pause', 'resume']);
      // A real voice note still pauses, and the next one at once again.
      r.onRecording(true);
      a.elapse(const Duration(seconds: 5));
      expect(did.length, 5);
      r.onRecording(false);
      a.elapse(const Duration(seconds: 1));
      r.onRecording(true);
      expect(did.length, 7);
      a.elapse(const Duration(seconds: 2));
    });
  });

  test('a song the person paused stays paused', () {
    fakeAsync((a) {
      playing = false;
      make()
        ..onRecording(true)
        ..onRecording(false);
      a.elapse(const Duration(seconds: 5));
      expect(did, isEmpty);
    });
  });

  test('a second voice note right after the first keeps it paused', () {
    fakeAsync((a) {
      final r = make()
        ..onRecording(true)
        ..onRecording(false);
      a.elapse(const Duration(milliseconds: 500));
      r.onRecording(true);
      a.elapse(const Duration(seconds: 5));
      expect(did, ['pause']);
      r.onRecording(false);
      a.elapse(const Duration(seconds: 1));
      expect(did, ['pause', 'resume']);
    });
  });

  test('play pressed or the car gone: the recording no longer decides', () {
    fakeAsync((a) {
      final r = make()..onRecording(true);
      r.forget();
      r.onRecording(false);
      a.elapse(const Duration(seconds: 5));
      expect(did, ['pause']);
    });
  });

  test('the sound given back mid-recording waits for the end', () {
    fakeAsync((a) {
      playing = false; // the sound request paused it first
      final r = make();
      expect(r.holdResume(), isFalse);
      r.onRecording(true);
      expect(r.holdResume(), isTrue);
      r.onRecording(false);
      a.elapse(const Duration(seconds: 1));
      expect(did, ['resume']);
    });
  });

  test('off with "Pause for phone calls"', () {
    enabled = false;
    make().onRecording(true);
    expect(did, isEmpty);
  });

  test('one car press sent twice counts once, a real double press twice', () {
    final e = ClickEcho();
    final t = DateTime(2026, 12, 24, 12, 13, 55, 289);
    expect(e.isEcho(t), isFalse);
    expect(e.isEcho(t.add(const Duration(milliseconds: 7))), isTrue);
    expect(e.isEcho(t.add(const Duration(milliseconds: 250))), isFalse);
  });
}
