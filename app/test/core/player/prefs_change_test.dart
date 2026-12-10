import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_prefs.dart';

void main() {
  group('PlayerPrefs equality', () {
    test('same values are equal, a changed switch is not', () {
      expect(const PlayerPrefs(), const PlayerPrefs());
      expect(const PlayerPrefs().hashCode, const PlayerPrefs().hashCode);
      expect(const PlayerPrefs(), isNot(const PlayerPrefs(lockscreenCoverBlur: true)));
      expect(const PlayerPrefs(), isNot(const PlayerPrefs(fadeMs: 300)));
    });
  });

  group('notificationPrefsDelta (fake prefs signal)', () {
    test('the like button switched off: controls are republished', () {
      final d = notificationPrefsDelta(const PlayerPrefs(), const PlayerPrefs(notifLikeButton: false));
      expect(d.likeButtonChanged, isTrue);
      expect(d.coverBlurChanged, isFalse);
      expect(d.any, isTrue);
    });

    test('the blur switched on: the current cover is loaded again', () {
      final d = notificationPrefsDelta(const PlayerPrefs(), const PlayerPrefs(lockscreenCoverBlur: true));
      expect(d.coverBlurChanged, isTrue);
      expect(d.likeButtonChanged, isFalse);
    });

    test('other switches change nothing in the notification', () {
      final d = notificationPrefsDelta(const PlayerPrefs(), const PlayerPrefs(fadeMs: 150, skipSilence: true, pauseOnCall: false));
      expect(d.any, isFalse);
    });

    test('a sequence of signals only reacts to real changes', () {
      var applied = const PlayerPrefs();
      var heartPublishes = 0;
      var artReloads = 0;
      for (final next in const [
        PlayerPrefs(notifLikeButton: false),
        PlayerPrefs(notifLikeButton: false, fadeMs: 300),
        PlayerPrefs(notifLikeButton: false, fadeMs: 300, lockscreenCoverBlur: true),
        PlayerPrefs(notifLikeButton: true, fadeMs: 300, lockscreenCoverBlur: true),
      ]) {
        final d = notificationPrefsDelta(applied, next);
        applied = next;
        if (d.likeButtonChanged) heartPublishes++;
        if (d.coverBlurChanged) artReloads++;
      }
      expect((heartPublishes, artReloads), (2, 1));
    });
  });
}
