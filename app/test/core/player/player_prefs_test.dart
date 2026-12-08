// ignore_for_file: experimental_member_use
import 'package:audio_session/audio_session.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/bootstrap.dart';
import 'package:serene_music/core/player/lockscreen_art.dart';
import 'package:serene_music/core/player/player_math.dart';
import 'package:serene_music/core/player/player_prefs.dart';

void main() {
  group('settings parsing', () {
    test('defaults when nothing is saved', () {
      final p = PlayerPrefs.fromRaw((_) => null);
      expect(p.resumeOnConnect, false);
      expect(p.pauseOnCall, true);
      expect(p.pauseOnVolumeZero, false);
      expect(p.duckOnNotification, true);
      expect(p.skipSilence, false);
      expect(p.fadeMs, 0);
      expect(p.notifLikeButton, true);
      expect(p.lockscreenCoverBlur, false);
    });
    test('bools accept true/"true" and false/"false"', () {
      expect(parseBoolSetting('true', false), true);
      expect(parseBoolSetting('"true"', false), true);
      expect(parseBoolSetting('"false"', true), false);
      expect(parseBoolSetting('0', true), false);
      expect(parseBoolSetting('nonsense', true), true);
    });
    test('fade is one of 0, 150, 300, 500', () {
      expect(parseFadeMs('"300"'), 300);
      expect(parseFadeMs('500'), 500);
      expect(parseFadeMs('140'), 150);
      expect(parseFadeMs('-4'), 0);
      expect(parseFadeMs(null), 0);
    });
    test('values come through fromRaw', () {
      final raw = {
        'resume_on_connect': '"true"',
        'pause_on_call': 'false',
        'fade_ms': '"150"',
        'skip_silence': 'true',
      };
      final p = PlayerPrefs.fromRaw((k) => raw[k]);
      expect(p.resumeOnConnect, true);
      expect(p.pauseOnCall, false);
      expect(p.fadeMs, 150);
      expect(p.skipSilence, true);
    });
  });

  group('resume on connect', () {
    test('only when on, we paused for the removal, and a song is loaded', () {
      bool r({bool on = true, bool paused = true, bool playing = false, bool track = true}) =>
          shouldResumeOnConnect(
            enabled: on,
            pausedByDisconnect: paused,
            playing: playing,
            hasTrack: track,
          );
      expect(r(), true);
      expect(r(on: false), false);
      expect(r(paused: false), false);
      expect(r(playing: true), false);
      expect(r(track: false), false);
    });
    test('which devices count', () {
      expect(isExternalOutput(AudioDeviceType.bluetoothA2dp), true);
      expect(isExternalOutput(AudioDeviceType.wiredHeadphones), true);
      expect(isExternalOutput(AudioDeviceType.builtInSpeaker), false);
    });
  });

  group('skip silence filter', () {
    test('off leaves the filter as before', () {
      expect(buildAudioFilter(mono: false, balance: 0), '');
    });
    test('on trims the start only', () {
      final f = buildAudioFilter(mono: false, balance: 0, skipSilence: true);
      expect(f, contains('silenceremove=start_periods=1'));
      expect(f, isNot(contains('stop_periods')));
    });
    test('joins with mono', () {
      final f = buildAudioFilter(mono: true, balance: 0, skipSilence: true);
      expect(f, startsWith('lavfi=[pan=stereo'));
      expect(f, contains(',lavfi=[silenceremove'));
    });
  });

  test('lock-screen art file names differ for blur', () {
    expect(lockscreenArtName('https://x/y.jpg', blur: false), endsWith('.png'));
    expect(
      lockscreenArtName('https://x/y.jpg', blur: true),
      isNot(lockscreenArtName('https://x/y.jpg', blur: false)),
    );
  });
}
