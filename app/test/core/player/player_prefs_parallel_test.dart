import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_prefs.dart';

void main() {
  group('parallel load', () {
    test('gives the same values as reading one by one', () async {
      final raw = {
        'resume_on_connect': 'true',
        'pause_on_call': 'false',
        'pause_on_volume_zero': '"true"',
        'fade_ms': '"300"',
        'lockscreen_cover_blur': 'true',
      };
      var running = 0;
      var peak = 0;
      final loaded = await PlayerPrefs.load(
        read: (k) async {
          running++;
          if (running > peak) peak = running;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          running--;
          return raw[k];
        },
      );
      final expected = PlayerPrefs.fromRaw((k) => raw[k]);
      expect(loaded.resumeOnConnect, expected.resumeOnConnect);
      expect(loaded.pauseOnCall, expected.pauseOnCall);
      expect(loaded.pauseOnVolumeZero, expected.pauseOnVolumeZero);
      expect(loaded.duckOnNotification, expected.duckOnNotification);
      expect(loaded.skipSilence, expected.skipSilence);
      expect(loaded.fadeMs, 300);
      expect(loaded.notifLikeButton, expected.notifLikeButton);
      expect(loaded.lockscreenCoverBlur, true);
      expect(loaded.goodPartStart, false);
      expect(loaded.djMixSeconds, 0);
      expect(loaded.djVoice, false);
      expect(peak, 11, reason: 'all the reads are in flight together');
    });

    test('a failing read gives that setting its default', () async {
      final loaded = await PlayerPrefs.load(
        read: (k) async {
          if (k == 'pause_on_call') throw StateError('x');
          return k == 'skip_silence' ? 'true' : null;
        },
      );
      expect(loaded.pauseOnCall, true);
      expect(loaded.skipSilence, true);
    });
  });
}
