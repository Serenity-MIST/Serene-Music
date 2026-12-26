// ignore_for_file: experimental_member_use
/// Starts everything the player needs: libmpv, the audio session (focus,
/// headphones unplugged), the player itself and the media notification.
library;

import '../../diagnostics/device_events.dart';
import 'dart:async';
import 'dart:ffi' show DynamicLibrary;
import 'dart:io' show Platform;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import '../device/device_links.dart' show appLog;
import 'audio_handler.dart';
import '../desktop/desktop.dart';
import '../desktop/desktop_equaliser.dart';
import 'eq_controller.dart';
import 'focus_policy.dart';
import 'log_safe.dart';
import 'mpv_guard.dart';
import 'player_prefs.dart';
import 'serene_player.dart';

Future<SerenePlayer>? _starting;
SereneAudioHandler? _handler;

/// The notification service must never hold up boot.
const Duration audioServiceInitTimeout = Duration(seconds: 8);

/// The media-session handler, once [startPlayerCore] has finished.
SereneAudioHandler? get sereneAudioHandler => _handler;

EqController? _eq;

/// The equaliser, once [startPlayerCore] has finished.
EqController? get sereneEqualiser => _eq;

/// Safe to call more than once: later calls return the same player.
///
/// [coreReady] completes when the Rust core is started. libmpv and the audio
/// session are set up while it is still starting; the player itself (which
/// listens to core events) and its prefs wait for it.
Future<SerenePlayer> startPlayerCore({Future<void>? coreReady}) =>
    _starting ??= _start(coreReady);

Future<SerenePlayer> _start(Future<void>? coreReady) async {
  try {
    MediaKit.ensureInitialized();
    _guardPlayers();
    // Needs no core: runs beside the core start.
    final session = _openSession();
    await coreReady;
    final player = await SerenePlayer.create();
    final audioSession = await session;
    await player.reloadPrefs();
    // Before the first song is opened. Does nothing while the equaliser is off.
    final eq = _eq = isDesktop ? EqController(const DesktopEqOutput(), calls: DesktopEqCalls(player)) : EqController(player);
    await eq.start().timeout(const Duration(seconds: 2), onTimeout: () {});
    _listenToSession(audioSession, player);
    watchAudioSession(audioSession);
    final handler = SereneAudioHandler(player);
    final init = AudioService.init(
      builder: () => handler,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'music.serene.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: false,
        // Stay a foreground (protected) service while paused too, so Android
        // does not close Serene after a car or headset pause and the car's
        // play button resumes it straight away.
        androidStopForegroundOnPause: false,
      ),
    );
    try {
      _handler = await init.timeout(audioServiceInitTimeout);
    } on TimeoutException {
      debugPrint('audio service init: timed out, continuing without it');
      // If it finishes later, pick it up then.
      unawaited(init.then<void>(
        (h) => _handler = h,
        onError: (Object e) => debugPrint('audio service init failed: ${logSafe('$e')}'),
      ));
    }
    return player;
  } catch (_) {
    _starting = null; // allow a retry after a failed start
    rethrow;
  }
}

Future<AudioSession> _openSession() async {
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.music());
  return session;
}

void _listenToSession(AudioSession session, SerenePlayer player) {
  // Remember if we paused because of an interruption, so only then we resume.
  var pausedByInterruption = false;

  // Let go of the media button (and the sound) when we gave up the sound or
  // have been paused a while, so car buttons reach the app that is playing.
  late final ReleaseTimer release;
  release = ReleaseTimer(hold: () => pausedByInterruption, onRelease: () {
    appLog('[focus] letting go of the media button');
    sereneAudioHandler?.releaseMediaButton();
    unawaited(_guard(() => session.setActive(false)));
  });

  // Paused or stopped by hand: nothing may start it again by itself.
  player.onPersonStopped = () => pausedByInterruption = false;

  // Ask Android for the sound when we start playing; if it says no, pause.
  var wasPlaying = player.snapshot.playing;
  player.snapshots.listen((s) {
    notePlaying(s.playing);
    release.onPlayingChanged(s.playing);
    if (s.playing && !wasPlaying) {
      player.setDucked(false);
      unawaited(() async {
        final ok = await _guard(
          // Android then tells us instead of turning Serene down behind our
          // back, which ignored "Lower the volume for notifications". (Said
          // here and not in the session's configuration, where audio_session
          // would make it a pause.)
          () => session.setActive(true, androidWillPauseWhenDucked: true),
        ) ?? true;
        appLog('[focus] Android ${ok ? 'gave' : 'refused'} Serene the sound');
        if (!ok) {
          appLog('[focus] sound refused, pausing');
          unawaited(player.pause(byPerson: false));
        }
      }());
    }
    wasPlaying = s.playing;
  });

  FocusLoss kind(AudioInterruptionType t) => switch (t) {
    AudioInterruptionType.duck => FocusLoss.duck,
    AudioInterruptionType.pause => FocusLoss.transient,
    AudioInterruptionType.unknown => FocusLoss.permanent,
  };

  session.interruptionEventStream.listen((event) async {
    final loss = kind(event.type);
    if (event.begin) {
      final o = onInterruptionBegin(
        loss: loss,
        pauseOnCall: player.prefs.pauseOnCall,
        duckOnNotification: player.prefs.duckOnNotification,
        playing: player.wantsSound,
        pausedByInterruption: pausedByInterruption,
      );
      // Only a lowered volume ends with "raise it again".
      if (loss != FocusLoss.duck) player.setDucked(false);
      pausedByInterruption = o.pausedByInterruption;
      switch (o.action) {
        case FocusAction.duck:
          player.setDucked(true);
        case FocusAction.pause:
          player.pause(byPerson: false);
        case FocusAction.pauseAndRelease:
          appLog('[focus] another app took the sound, pausing');
          // Also while it waits for signal, or it would start over that app.
          if (player.wantsSound) player.pause(byPerson: false);
          release.releaseNow();
        default:
          break;
      }
    } else {
      final other = loss == FocusLoss.transient && pausedByInterruption
          ? await otherMusicActive(player)
          : false;
      final o = onInterruptionEnd(
        loss: loss,
        pausedByInterruption: pausedByInterruption,
        otherMusicActive: other,
      );
      if (pausedByInterruption && other) {
        appLog('[focus] resume after interruption skipped: another app plays');
      }
      pausedByInterruption = o.pausedByInterruption;
      switch (o.action) {
        case FocusAction.unduck:
          player.setDucked(false);
        case FocusAction.resume:
          player.play();
        default:
          break;
      }
    }
  });

  // Headphones unplugged (or a Bluetooth speaker gone): pause, and remember
  // it so "Resume on connect" can start again when something connects.
  DateTime? pausedByDisconnectAt;
  session.becomingNoisyEventStream.listen((_) {
    if (player.snapshot.playing) pausedByDisconnectAt = DateTime.now();
    player.pause();
  });

  // Headphones or a Bluetooth speaker connected: resume if we paused for
  // their removal in the last 10 minutes and nothing else started since.
  session.devicesChangedEventStream.listen((event) async {
    final connected = event.devicesAdded.any(
      (d) => d.isOutput && isExternalOutput(d.type),
    );
    final at = pausedByDisconnectAt;
    if (!connected || at == null) return;
    final fresh = DateTime.now().difference(at) < const Duration(minutes: 10);
    final resume = fresh &&
        shouldResumeOnConnect(
          enabled: player.prefs.resumeOnConnect,
          pausedByDisconnect: true,
          playing: player.snapshot.playing,
          hasTrack: player.snapshot.track != null,
        );
    pausedByDisconnectAt = null;
    if (!resume) return;
    if (!mayStartAutomatically(otherMusicActive: await otherMusicActive(player))) {
      appLog('[focus] resume on connect skipped: another app is playing');
      return;
    }
    player.play();
  });
}

/// Runs a platform call; null if it throws (e.g. off Android).
Future<T?> _guard<T>(Future<T> Function() call) async {
  try {
    return await call();
  } catch (e) {
    debugPrint('[focus] ${logSafe('$e')}');
    return null;
  }
}

/// Headphones, headsets, USB audio and Bluetooth music outputs (not the
/// phone's own speaker or earpiece).
bool isExternalOutput(AudioDeviceType type) => const {
  AudioDeviceType.wiredHeadphones,
  AudioDeviceType.wiredHeadset,
  AudioDeviceType.bluetoothA2dp,
  AudioDeviceType.bluetoothSco,
  AudioDeviceType.usbAudio,
  AudioDeviceType.hdmi,
}.contains(type);

/// See `mpv_guard.dart`. Without it music still plays, so a failure is only logged.
void _guardPlayers() {
  if (kDebugMode || !Platform.isAndroid) return;
  try {
    MpvGuard.use(MpvGuardLib(DynamicLibrary.open('libserene_api.so'), DynamicLibrary.open('libmpv.so')));
    appLog('[player] players left behind by a restart are closed');
  } catch (e) {
    appLog('[player] left-over players are not closed: $e');
  }
}
