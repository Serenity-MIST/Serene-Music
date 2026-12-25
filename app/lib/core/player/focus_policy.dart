/// Decisions about audio focus and the media button, kept free of Android
/// calls so they can be unit-tested. bootstrap.dart and audio_handler.dart
/// only wire them up.
library;

import 'dart:async';

/// How long Serene sits paused before it lets go of the media button.
const Duration releaseMediaButtonAfter = Duration(minutes: 5);

/// What another app (or a call) asked of us.
enum FocusLoss {
  /// Lower the volume for a moment.
  duck,

  /// Stop for a moment and expect us back (a call).
  transient,

  /// Another app took the sound for good.
  permanent,
}

enum FocusAction {
  /// Do nothing.
  none,
  duck,
  unduck,

  /// Pause; we may resume at the end of the interruption.
  pause,

  /// Pause, never resume, and let go of the media button.
  pauseAndRelease,
  resume,
}

class FocusOutcome {
  const FocusOutcome(this.action, {required this.pausedByInterruption});
  final FocusAction action;

  /// The new value of "we paused because of this interruption".
  final bool pausedByInterruption;
}

/// An interruption began.
FocusOutcome onInterruptionBegin({
  required FocusLoss loss,
  required bool pauseOnCall,
  required bool duckOnNotification,
  required bool playing,
  required bool pausedByInterruption,
}) {
  switch (loss) {
    case FocusLoss.duck:
      return FocusOutcome(
        duckOnNotification ? FocusAction.duck : FocusAction.none,
        pausedByInterruption: pausedByInterruption,
      );
    case FocusLoss.permanent:
      // Whatever "Pause for phone calls" says.
      return const FocusOutcome(
        FocusAction.pauseAndRelease,
        pausedByInterruption: false,
      );
    case FocusLoss.transient:
      if (!pauseOnCall || !playing) {
        return FocusOutcome(
          FocusAction.none,
          pausedByInterruption: pausedByInterruption,
        );
      }
      return const FocusOutcome(
        FocusAction.pause,
        pausedByInterruption: true,
      );
  }
}

/// An interruption ended. Resume only if we paused for it and nobody else
/// is playing.
FocusOutcome onInterruptionEnd({
  required FocusLoss loss,
  required bool pausedByInterruption,
  required bool otherMusicActive,
}) {
  switch (loss) {
    case FocusLoss.duck:
      return FocusOutcome(
        FocusAction.unduck,
        pausedByInterruption: pausedByInterruption,
      );
    case FocusLoss.permanent:
      return const FocusOutcome(
        FocusAction.none,
        pausedByInterruption: false,
      );
    case FocusLoss.transient:
      final resume = pausedByInterruption && !otherMusicActive;
      return FocusOutcome(
        resume ? FocusAction.resume : FocusAction.none,
        pausedByInterruption: false,
      );
  }
}

/// May Serene start by itself (resume after a call, resume on connect, the
/// car or headset play button)? Never while another app is playing.
bool mayStartAutomatically({required bool otherMusicActive}) =>
    !otherMusicActive;

/// Should the media session be told about this state? Once released, it
/// stays idle until Serene plays again.
bool shouldPublishState({required bool released, required bool playing}) =>
    !released || playing;

typedef TimerFactory = Timer Function(Duration after, void Function() fire);

/// Lets go of the media button after Serene has been paused for [after].
class ReleaseTimer {
  ReleaseTimer({
    required this.onRelease,
    this.hold,
    this.after = releaseMediaButtonAfter,
    TimerFactory? timerFactory,
  }) : _factory = timerFactory ?? Timer.new;

  final void Function() onRelease;

  /// True while a call paused the music: whoever lets go is never told that
  /// the call ended, so the music would stay off.
  final bool Function()? hold;
  final Duration after;
  final TimerFactory _factory;
  Timer? _timer;
  bool _released = false;

  /// True between letting go and the next play.
  bool get released => _released;

  /// Tell it whether Serene is playing. Returns true when this play comes
  /// after a release (the session must be brought back).
  bool onPlayingChanged(bool playing) {
    if (playing) {
      _timer?.cancel();
      _timer = null;
      final wasReleased = _released;
      _released = false;
      return wasReleased;
    }
    if (_timer == null && !_released) {
      _timer = _factory(after, _due);
    }
    return false;
  }

  /// Let go now (another app took the sound for good).
  void releaseNow() {
    if (_released) return;
    _fire();
  }

  void _due() {
    _timer = null;
    if (hold?.call() ?? false) {
      _timer = _factory(after, _due);
    } else {
      _fire();
    }
  }

  void _fire() {
    _timer?.cancel();
    _timer = null;
    _released = true;
    onRelease();
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Serene's own stream can stay "active" for a moment after it pauses.
const Duration ownSoundGrace = Duration(seconds: 2);

/// Is the active music really another app's? Not if Serene played within
/// [ownSoundGrace].
bool isOtherMusic({
  required bool musicActive,
  required DateTime? lastPlayedAt,
  required DateTime now,
}) {
  if (!musicActive) return false;
  if (lastPlayedAt != null && now.difference(lastPlayedAt) <= ownSoundGrace) {
    return false;
  }
  return true;
}

/// Some cars send one press of play twice, a few ms apart. No finger presses
/// that fast, so the second one is the same press.
class ClickEcho {
  static const Duration window = Duration(milliseconds: 150);
  DateTime? _last;

  bool isEcho(DateTime now) {
    final last = _last;
    if (last != null && now.difference(last) < window) return true;
    _last = now;
    return false;
  }
}

/// Pauses while another app records (a voice note). In a car the music holds
/// the Bluetooth link the microphone needs, so the pause has no fade. When the
/// recording ends the music carries on after [resumeAfter] (the car switches
/// back to music), but only if the recording is what paused it.
///
/// Some phones open the microphone for a moment every time music starts.
/// Pausing for that would play and stop for ever, so after [_maxBlips] such
/// moments in a row a recording must last [blipWait] before it pauses.
class RecordingPause {
  RecordingPause({
    required this.isPlaying,
    required this.enabled,
    required this.pause,
    required this.resume,
    this.resumeAfter = const Duration(seconds: 1),
  });

  final bool Function() isPlaying;
  final bool Function() enabled;
  final void Function() pause;
  final void Function() resume;
  final Duration resumeAfter;

  bool _recording = false;
  bool _paused = false;
  Timer? _timer;

  static const Duration blipWait = Duration(milliseconds: 1000);
  static const int _maxBlips = 2;
  int _blips = 0;
  Timer? _long;

  void _pauseNow() {
    if (!enabled() || !isPlaying()) return; // still ours if paused just before
    _paused = true;
    pause();
  }

  void onRecording(bool recording) {
    if (recording == _recording) return;
    _recording = recording;
    _timer?.cancel();
    if (recording) {
      final wary = _blips >= _maxBlips;
      _long = Timer(blipWait, () {
        _long = null;
        _blips = 0; // a real recording
        if (wary) _pauseNow();
      });
      if (!wary) _pauseNow();
      return;
    }
    if (_long != null) {
      _long!.cancel();
      _long = null;
      _blips++;
    }
    if (_paused) {
      _timer = Timer(resumeAfter, () {
        if (!_paused) return;
        _paused = false;
        if (!isPlaying()) resume();
      });
    }
  }

  /// The other app gave the sound back while it still records: carry on when
  /// the recording ends. False when nothing records.
  bool holdResume() {
    if (!_recording || !enabled()) return false;
    _paused = true;
    return true;
  }

  /// Playing again, or paused by something else: that wins.
  void forget() {
    _paused = false;
    _timer?.cancel();
  }
}
