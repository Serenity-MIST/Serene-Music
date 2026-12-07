/// Starts everything the player needs: libmpv, the audio session (focus,
/// headphones unplugged), the player itself and the media notification.
library;

import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:media_kit/media_kit.dart';

import 'audio_handler.dart';
import 'serene_player.dart';

Future<SerenePlayer>? _starting;
SereneAudioHandler? _handler;

/// The media-session handler, once [startPlayerCore] has finished.
SereneAudioHandler? get sereneAudioHandler => _handler;

/// Safe to call more than once: later calls return the same player.
Future<SerenePlayer> startPlayerCore() => _starting ??= _start();

Future<SerenePlayer> _start() async {
  try {
    MediaKit.ensureInitialized();
    final player = await SerenePlayer.create();
    await _configureSession(player);
    final handler = SereneAudioHandler(player);
    _handler = await AudioService.init(
      builder: () => handler,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'music.serene.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: false,
        androidStopForegroundOnPause: true,
      ),
    );
    return player;
  } catch (_) {
    _starting = null; // allow a retry after a failed start
    rethrow;
  }
}

Future<void> _configureSession(SerenePlayer player) async {
  final session = await AudioSession.instance;
  await session.configure(const AudioSessionConfiguration.music());

  // Remember if we paused because of an interruption, so only then we resume.
  var pausedByInterruption = false;

  session.interruptionEventStream.listen((event) {
    if (event.begin) {
      switch (event.type) {
        case AudioInterruptionType.duck:
          player.setDucked(true);
        case AudioInterruptionType.pause:
        case AudioInterruptionType.unknown:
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

  // Headphones unplugged.
  session.becomingNoisyEventStream.listen((_) => player.pause());
}
