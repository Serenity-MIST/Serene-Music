import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/focus_policy.dart';

FocusOutcome begin(
  FocusLoss loss, {
  bool pauseOnCall = true,
  bool duck = true,
  bool playing = true,
  bool paused = false,
}) => onInterruptionBegin(
  loss: loss,
  pauseOnCall: pauseOnCall,
  duckOnNotification: duck,
  playing: playing,
  pausedByInterruption: paused,
);

/// A timer we fire by hand.
class _FakeTimer implements Timer {
  _FakeTimer(this.fire);
  final void Function() fire;
  bool cancelled = false;
  @override
  void cancel() => cancelled = true;
  @override
  bool get isActive => !cancelled;
  @override
  int get tick => 0;
}

void main() {
  group('interruption begin', () {
    test('permanent loss, pause for calls on: pause and release', () {
      final o = begin(FocusLoss.permanent);
      expect(o.action, FocusAction.pauseAndRelease);
      expect(o.pausedByInterruption, isFalse);
    });

    test('permanent loss, pause for calls off: still pause and release', () {
      final o = begin(FocusLoss.permanent, pauseOnCall: false);
      expect(o.action, FocusAction.pauseAndRelease);
      expect(o.pausedByInterruption, isFalse);
    });

    test('permanent loss never resumes at the end', () {
      final o = onInterruptionEnd(
        loss: FocusLoss.permanent,
        pausedByInterruption: true,
        otherMusicActive: false,
      );
      expect(o.action, FocusAction.none);
      expect(o.pausedByInterruption, isFalse);
    });

    test('transient loss, pause for calls on: pause and remember', () {
      final o = begin(FocusLoss.transient);
      expect(o.action, FocusAction.pause);
      expect(o.pausedByInterruption, isTrue);
    });

    test('transient loss, pause for calls off: ignored', () {
      final o = begin(FocusLoss.transient, pauseOnCall: false);
      expect(o.action, FocusAction.none);
      expect(o.pausedByInterruption, isFalse);
    });

    test('transient loss while already paused: nothing to resume later', () {
      final o = begin(FocusLoss.transient, playing: false);
      expect(o.action, FocusAction.none);
      expect(o.pausedByInterruption, isFalse);
    });

    test('duck lowers the volume, or nothing when switched off', () {
      expect(begin(FocusLoss.duck).action, FocusAction.duck);
      expect(begin(FocusLoss.duck, duck: false).action, FocusAction.none);
      final end = onInterruptionEnd(
        loss: FocusLoss.duck,
        pausedByInterruption: false,
        otherMusicActive: false,
      );
      expect(end.action, FocusAction.unduck);
    });
  });

  group('interruption end', () {
    test('transient end resumes when we paused and nobody else plays', () {
      final o = onInterruptionEnd(
        loss: FocusLoss.transient,
        pausedByInterruption: true,
        otherMusicActive: false,
      );
      expect(o.action, FocusAction.resume);
      expect(o.pausedByInterruption, isFalse);
    });

    test('transient end is blocked when another app plays', () {
      final o = onInterruptionEnd(
        loss: FocusLoss.transient,
        pausedByInterruption: true,
        otherMusicActive: true,
      );
      expect(o.action, FocusAction.none);
      expect(o.pausedByInterruption, isFalse);
    });

    test('transient end does not resume if we did not pause', () {
      final o = onInterruptionEnd(
        loss: FocusLoss.transient,
        pausedByInterruption: false,
        otherMusicActive: false,
      );
      expect(o.action, FocusAction.none);
    });
  });

  group('automatic starts', () {
    test('resume on connect: allowed when nothing else plays', () {
      expect(mayStartAutomatically(otherMusicActive: false), isTrue);
    });

    test('resume on connect: blocked when another app plays', () {
      expect(mayStartAutomatically(otherMusicActive: true), isFalse);
    });

    test('media button play: blocked when other music is active', () {
      expect(mayStartAutomatically(otherMusicActive: true), isFalse);
    });

    test('media button play: allowed otherwise', () {
      expect(mayStartAutomatically(otherMusicActive: false), isTrue);
    });
  });

  group('own sound grace', () {
    final now = DateTime(2026, 12, 9, 12);

    test('inside the grace: music is Serene\'s, not blocked', () {
      expect(ownSoundGrace, const Duration(seconds: 2));
      expect(
        isOtherMusic(
          musicActive: true,
          lastPlayedAt: now.subtract(const Duration(seconds: 1)),
          now: now,
        ),
        isFalse,
      );
    });

    test('after the grace: music is another app\'s, blocked', () {
      expect(
        isOtherMusic(
          musicActive: true,
          lastPlayedAt: now.subtract(const Duration(seconds: 3)),
          now: now,
        ),
        isTrue,
      );
    });
  });

  group('release timer', () {
    late List<_FakeTimer> timers;
    late int released;
    late ReleaseTimer timer;

    setUp(() {
      timers = [];
      released = 0;
      timer = ReleaseTimer(
        onRelease: () => released++,
        timerFactory: (after, fire) {
          expect(after, releaseMediaButtonAfter);
          final t = _FakeTimer(fire);
          timers.add(t);
          return t;
        },
      );
    });

    test('lets go after 5 minutes paused', () {
      expect(releaseMediaButtonAfter, const Duration(minutes: 5));
      timer.onPlayingChanged(false);
      expect(released, 0);
      timers.single.fire();
      expect(released, 1);
      expect(timer.released, isTrue);
    });

    test('never while a call paused the music', () {
      var call = true;
      final t = ReleaseTimer(
        hold: () => call,
        onRelease: () => released++,
        timerFactory: (after, fire) {
          final t = _FakeTimer(fire);
          timers.add(t);
          return t;
        },
      )..onPlayingChanged(false);
      timers.last.fire();
      expect(released, 0);
      expect(t.released, isFalse);
      call = false;
      timers.last.fire();
      expect(released, 1);
    });

    test('a play cancels it', () {
      timer.onPlayingChanged(false);
      final cameBack = timer.onPlayingChanged(true);
      expect(timers.single.cancelled, isTrue);
      expect(cameBack, isFalse);
      expect(timer.released, isFalse);
    });

    test('repeated paused snapshots keep one timer', () {
      timer.onPlayingChanged(false);
      timer.onPlayingChanged(false);
      expect(timers.length, 1);
    });

    test('a play after release brings the session back', () {
      timer.releaseNow();
      expect(released, 1);
      // While released and paused, the state stays idle.
      expect(shouldPublishState(released: timer.released, playing: false),
          isFalse);
      timer.onPlayingChanged(false);
      expect(timers, isEmpty, reason: 'no new timer while released');
      final cameBack = timer.onPlayingChanged(true);
      expect(cameBack, isTrue);
      expect(timer.released, isFalse);
      // Playing again publishes the real (ready) state.
      expect(shouldPublishState(released: true, playing: true), isTrue);
      expect(shouldPublishState(released: timer.released, playing: false),
          isTrue);
    });
  });
}
