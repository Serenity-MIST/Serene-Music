// ignore_for_file: experimental_member_use
/// Starts everything the player needs: libmpv, the audio session (focus,
/// headphones unplugged), the player itself and the media notification.
library;

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'audio_handler.dart';
import 'player_prefs.dart';
import 'serene_player.dart';

Future<SerenePlayer>? _starting;
SereneAudioHandler? _handler;

/// The notification service must never hold up boot.
const Duration audioServiceInitTimeout = Duration(seconds: 8);

/// The media-session handler, once [startPlayerCore] has finished.
SereneAudioHandler? get sereneAudioHandler => _handler;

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
    // Needs no core: runs beside the core start.
    final session = _openSession();
    await coreReady;
    final player = await SerenePlayer.create();
    final audioSession = await session;
    await player.reloadPrefs();
    _listenToSession(audioSession, player);
    final handler = SereneAudioHandler(player);
    final init = AudioService.init(
      builder: () => handler,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'music.serene.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: true,
      ),
    );
    try {
      _handler = await init.timeout(audioServiceInitTimeout);
    } on TimeoutException {
      debugPrint('audio service init: timed out, continuing without it');
      // If it finishes later, pick it up then.
      unawaited(init.then<void>(
        (h) => _handler = h,
        onError: (Object e) => debugPrint('audio service init failed: $e'),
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

  session.interruptionEventStream.listen((event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          // "Lower the volume for notifications" can be switched off.
          if (player.prefs.duckOnNotification) player.setDucked(true);
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
          // "Pause for phone calls" can be switched off.
          if (!player.prefs.pauseOnCall) break;
          if (player.snapshot.playing) {
            pausedByInterruption = true;
            player.pause();
          }
      }
    } else {
      switch (event.type) {
        case AudioInterruptionType.duck:
          player.setDucked(false);
        case AudioInterruptionType.pause:
          if (pausedByInterruption) player.play();
          pausedByInterruption = false;
        case AudioInterruptionType.unknown:
          // Permanent loss: stay paused.
          pausedByInterruption = false;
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
  session.devicesChangedEventStream.listen((event) {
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
    if (resume) player.play();
  });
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
