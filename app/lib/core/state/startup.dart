/// Work done once after the player is up: audio settings, conditions
/// reporting and restoring (or alarm-starting) playback. Every step is
/// guarded so one failure doesn't stop the app.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../alarm/alarm.dart';
import '../bridge/bridge.dart' as api;
import '../player/player_providers.dart';
import '../player/serene_player.dart';
import 'audio_settings_provider.dart';
import 'conditions.dart';

Future<T?> _guard<T>(String what, Future<T> Function() f) async {
  try {
    return await f();
  } catch (e, st) {
    debugPrint('startup: $what failed: $e\n$st');
    return null;
  }
}

/// [container] is a ProviderContainer (or use `ProviderScope.containerOf`).
Future<void> runStartup(ProviderContainer container) async {
  final player = container.read(serenePlayerProvider);

  await _guard('audio settings', () async {
    final s = await container.read(audioSettingsProvider.future);
    await player.applyAudioSettings(s);
  });

  await _guard(
    'conditions',
    () => container.read(conditionsReporterProvider).start(),
  );

  // Repo lists live in memory only: fetch them again so added sources show
  // updates and "available" plugins. Network, so not awaited.
  _guard('refresh repos', api.refreshRepos).ignore();

  final alarm = container.read(sereneAlarmProvider);
  // The alarm can also fire while the app is already open.
  alarm.onAlarmFired(() async {
    if (await _guard('alarm launch check', alarm.consumeAlarmLaunch) ?? false) {
      await _alarmPlayback(player);
    }
  });
  final fromAlarm =
      await _guard('alarm launch check', alarm.consumeAlarmLaunch) ?? false;

  if (fromAlarm) {
    await _alarmPlayback(player);
  } else {
    await _guard('resume', () => api.resumePlayback(autoplay: false));
  }
}

/// Wake-up alarm: play the saved queue (or some songs) fading in over 30 s.
Future<void> _alarmPlayback(SerenePlayer player) async {
  // Start the ramp at silence before any audio loads.
  final fade = _guard(
    'fade in',
    () => player.fadeIn(const Duration(seconds: 30)),
  );
  await _guard('alarm playback', () async {
    final track = await api.resumePlayback(autoplay: true);
    if (track == null) {
      final found = await api.search(text: 'a', kinds: [], limit: 20);
      final ids = found.tracks.map((t) => t.id).toList();
      if (ids.isNotEmpty) {
        await api.playTracks(trackIds: ids, startIndex: 0, shuffle: false);
      }
    }
  });
  await fade;
}
