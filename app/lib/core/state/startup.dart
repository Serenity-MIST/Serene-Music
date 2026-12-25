/// Work done once after the player is up: audio settings, the alarm check
/// and restoring (or alarm-starting) playback. Every step is
/// guarded so one failure doesn't stop the app.
library;

import 'dart:async';
import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/mobile/you/alarm_settings.dart' show alarmProvider;
import '../alarm/alarm.dart';
import '../bridge/bridge.dart' as api;
import '../car/car_services.dart';
import '../desktop/desktop.dart';
import '../desktop/desktop_key.dart';
import '../device/device_info.dart';
import '../device/device_key.dart';
import '../device/device_links.dart' show appLog;
import '../device/download_keeper.dart';
import '../device/native_bridge.dart';
import '../device/resume_watch.dart';
import '../device/screen_up.dart';
import '../player/player_providers.dart';
import '../player/player_types.dart';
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

/// Starts the conditions reporter (its first report kicks the download
/// queue). Deferred until after the first frame by main.dart.
///
/// Also starts what depends on it: song downloads that keep going while the
/// app is hidden, and the look at the network (and a sync) on coming back.
Future<void> startConditions(ProviderContainer container) async {
  final conditions = container.read(conditionsReporterProvider);
  await _guard('conditions', conditions.start);
  await _guard('keep going', () async {
    final keeper = SereneNative.onAndroid ? (DownloadKeeper.real()..start()) : null;
    ResumeWatch(checkNetwork: () => _reportFreshNetwork(conditions.device), onResumed: keeper?.look).start();
  });
}

/// Android may not say that the network changed while the app was hidden, so
/// the reporter's last known one can be old: ask afresh.
Future<void> _reportFreshNetwork(SereneDevice device) async {
  final network = networkKindFrom(await Connectivity().checkConnectivity(), metered: await device.isMetered());
  final charging = await _guard('charging', device.isCharging) ?? false;
  final free = await _guard('free space', device.freeBytes);
  await api.setDeviceConditions(
    conditions: api.DeviceConditions(network: network, charging: charging, freeBytes: free),
  );
}

/// Repo lists live in memory only: fetch them again so added sources show
/// updates and "available" plugins. Network. Deferred by main.dart.
Future<void> refreshReposAgain() => _guard('refresh repos', api.refreshRepos);

/// [container] is a ProviderContainer (or use ProviderScope.containerOf).
///
/// The alarm check stays early so an alarm launch plays promptly. Restoring
/// the saved song waits for [firstFrame] (when given) so Home isn't held up.
/// Conditions and repo refresh are not here: see [startConditions] and
/// [refreshReposAgain].
Future<void> runStartup(
  ProviderContainer container, {
  Future<void>? firstFrame,
}) async {
  final player = container.read(serenePlayerProvider);

  await _guard('audio settings', () async {
    final s = await container.read(audioSettingsProvider.future);
    await player.applyAudioSettings(s);
  });

  // The key for saved AI keys: beside the rest, nothing waits for it.
  if (SereneNative.onAndroid) unawaited(giveCoreItsKey());
  if (isDesktop) unawaited(giveCoreItsKey(read: desktopDeviceKey));

  final alarm = container.read(sereneAlarmProvider);
  // Nothing outside Serene keeps a PC's alarm: set the next one at each start and after each ring.
  Future<void> setPcAlarm({bool rang = false}) => _guard('alarm set', () async {
    final s = await container.read(alarmProvider.future);
    if (s.on) await container.read(alarmProvider.notifier).save(rang && s.days.isEmpty ? s.copyWith(on: false) : s);
  });
  if (isDesktop) unawaited(setPcAlarm());
  // The alarm can also fire while the app is already open.
  alarm.onAlarmFired(() async {
    if (isDesktop) unawaited(setPcAlarm(rang: true));
    if (await _guard('alarm launch check', alarm.consumeAlarmLaunch) ?? false) {
      await _alarmPlayback(player);
    }
  }, onStop: () => _stopAlarm(player));
  final fromAlarm =
      await _guard(
        'alarm launch check',
        () => askScreen(
          'alarm launch',
          alarm.consumeAlarmLaunch,
          later: (fired) async {
            if (fired) await _alarmPlayback(player);
          },
        ),
      ) ??
      false;

  if (fromAlarm) {
    await _alarmPlayback(player);
  } else {
    if (firstFrame != null) await firstFrame;
    await _guard('resume', () => api.resumePlayback(autoplay: false));
  }
  await _guard('car and night', () => startCarAndNight(player));
}

/// What the alarm plays: a song ([AlarmTargetKind.track]), an album / playlist
/// / mix / artist ([AlarmTargetKind.context]) or the saved queue.
enum AlarmTargetKind { track, context, resume }

class AlarmTarget {
  const AlarmTarget.resume() : kind = AlarmTargetKind.resume, id = null, contextType = null;
  const AlarmTarget.track(String this.id) : kind = AlarmTargetKind.track, contextType = null;
  const AlarmTarget.context(api.ContextType this.contextType, String this.id) : kind = AlarmTargetKind.context;

  final AlarmTargetKind kind;
  final String? id;
  final api.ContextType? contextType;
}

class AlarmPlan {
  const AlarmPlan({this.target = const AlarmTarget.resume(), this.fadeSeconds = 30, this.volume = 0.7});

  final AlarmTarget target;

  /// 0 = start at full volume.
  final int fadeSeconds;

  /// 0..1.
  final double volume;
}

/// The device settings the Alarm page writes (all JSON): `alarm_song` is a
/// song id string or null (= last queue; "playlist:ID", "album:ID", "mix:ID",
/// "artist:ID" and "liked:" name a context), `alarm_fade` is a bool (on = 30 s;
/// a number is taken as seconds) and `alarm_volume` is 0..1 (a number above 1
/// up to 100 is read as a percent). Anything malformed falls back calmly.
AlarmPlan planAlarm(Map<String, String?> settings) {
  Object? get(String k) {
    final raw = settings[k];
    if (raw == null) return null;
    try {
      return jsonDecode(raw);
    } catch (_) {
      return null;
    }
  }

  final song = get('alarm_song');
  var target = const AlarmTarget.resume();
  if (song is String && song.trim().isNotEmpty) {
    final s = song.trim();
    final i = s.indexOf(':');
    const kinds = {
      'playlist': api.ContextType.playlist,
      'album': api.ContextType.album,
      'mix': api.ContextType.mix,
      'artist': api.ContextType.artist,
      'liked': api.ContextType.liked,
    };
    if (i > 0 && kinds.containsKey(s.substring(0, i))) {
      final type = kinds[s.substring(0, i)]!;
      final id = s.substring(i + 1).trim();
      if (type == api.ContextType.liked || id.isNotEmpty) {
        target = AlarmTarget.context(type, id);
      }
    } else if (s != 'last' && s != 'queue') {
      target = AlarmTarget.track(s);
    }
  }

  final fade = get('alarm_fade');
  final fadeSeconds = fade is num
      ? fade.round().clamp(0, 600).toInt()
      : (fade == false ? 0 : 30);

  final vol = get('alarm_volume');
  var volume = 0.7;
  if (vol is num && vol.isFinite) {
    final v = vol.toDouble();
    volume = (v > 1 ? v / 100 : v).clamp(0.0, 1.0).toDouble();
  }
  return AlarmPlan(target: target, fadeSeconds: fadeSeconds, volume: volume);
}

/// Plays [plan]: sets the alarm volume, fades in, plays the target (the saved
/// queue if nothing was chosen or the chosen item can't be played), and puts
/// [normalVolume] back once playback has stopped for [settle] (changing songs also
/// stops for a moment). Everything is injectable.
Future<void> runAlarmPlan(
  AlarmPlan plan, {
  required Future<void> Function(String trackId) playTrack,
  required Future<void> Function(api.ContextType type, String id) playContext,
  required Future<Object?> Function() resume,
  required Future<void> Function(Duration d) fadeIn,
  required Future<void> Function(double v) setVolume,
  required Stream<bool> playing,
  double normalVolume = 1.0,
  Duration settle = Duration.zero,
}) async {
  // Give the person's own volume back when playback is paused or stopped. Listening starts
  // before the music does, or a quick start would be missed.
  var wasPlaying = false;
  Timer? stopping;
  late StreamSubscription<bool> sub;
  sub = playing.listen((p) {
    stopping?.cancel();
    if (p) {
      wasPlaying = true;
    } else if (wasPlaying) {
      void restore() {
        sub.cancel();
        _guard('restore volume', () => setVolume(normalVolume));
      }

      settle == Duration.zero ? restore() : stopping = Timer(settle, restore);
    }
  });

  await _guard('alarm volume', () => setVolume(plan.volume));
  // Start the ramp at silence before any audio loads.
  final fade = _guard('fade in', () => fadeIn(Duration(seconds: plan.fadeSeconds)));

  var started = false;
  final t = plan.target;
  if (t.kind != AlarmTargetKind.resume) {
    started =
        await _guard('alarm playback', () async {
          if (t.kind == AlarmTargetKind.track) {
            await playTrack(t.id!);
          } else {
            await playContext(t.contextType!, t.id ?? '');
          }
          return true;
        }) ??
        false;
  }
  if (!started) await _guard('alarm resume', resume);
  await fade;
}

/// True once music is really heard (the place in the song moves on), false when that
/// hasn't happened within [within].
Future<bool> heardWithin(Stream<PlayerSnapshot> snapshots, Duration within) async {
  Duration? from;
  try {
    await snapshots.firstWhere((s) {
      if (!s.playing || s.buffering) {
        from = null;
        return false;
      }
      final start = from ??= s.position;
      // Another song: count again from its start.
      if (s.position < start) from = s.position;
      return s.position - from! >= const Duration(milliseconds: 500);
    }).timeout(within);
    return true;
  } on TimeoutException {
    return false;
  } on StateError {
    return false; // the player is gone
  }
}

/// An alarm must be heard. No sound after a while (no internet, a source that is down):
/// a downloaded song instead, then the phone's own alarm sound until music does play.
/// [stopped] says that the person has stopped the alarm.
Future<void> makeSureAlarmIsHeard({
  required Future<bool> Function(Duration within) heard,
  required Future<List<String>> Function() downloaded,
  required Future<void> Function(List<String> trackIds) play,
  required Future<void> Function() ring,
  required Future<void> Function() hideRing,
  required Future<void> Function() pause,
  required bool Function() stopped,
}) async {
  if (await heard(const Duration(seconds: 20)) || stopped()) return;
  final ids = await _guard('alarm downloads', downloaded) ?? const [];
  if (stopped()) return;
  if (ids.isNotEmpty) {
    appLog('[alarm] no sound yet: playing downloaded songs');
    await _guard('alarm download', () => play(ids));
    if (await heard(const Duration(seconds: 15)) || stopped()) return;
  }
  appLog('[alarm] no sound yet: ringing with the phone\'s own sound');
  await _guard('alarm ring', ring);
  final music = await heard(const Duration(minutes: 5));
  if (stopped()) return;
  // Still nothing: music must not burst in an hour later.
  await _guard('alarm handover', music ? hideRing : pause);
}

/// Goes up with every alarm and every Stop, so an older one knows it is over.
int _alarmRun = 0;

Future<void> _stopAlarm(SerenePlayer player) async {
  _alarmRun++;
  await _guard('alarm stop', player.pause);
}

/// Wake-up alarm: plays what the Alarm page chose, at its volume and fade.
Future<void> _alarmPlayback(SerenePlayer player) async {
  final run = ++_alarmRun;
  final settings = <String, String?>{};
  for (final k in const ['alarm_song', 'alarm_fade', 'alarm_volume']) {
    settings[k] = await _guard<String?>('alarm setting $k', () => api.getDeviceSetting(key: k));
  }
  if (run != _alarmRun) return;
  unawaited(makeSureAlarmIsHeard(
    heard: (within) => heardWithin(player.snapshots, within),
    downloaded: () async {
      final done = [for (final d in await api.listDownloads(status: api.DownloadStatus.done)) d.trackId]..shuffle();
      return done.take(50).toList();
    },
    play: (ids) => api.playTracks(trackIds: ids, startIndex: 0, shuffle: false),
    ring: () => const SereneNative().call<void>('alarmRing'),
    hideRing: () => const SereneNative().call<void>('alarmHide'),
    pause: player.pause,
    stopped: () => run != _alarmRun,
  ));
  await runAlarmPlan(
    planAlarm(settings),
    playTrack: (id) => api.playTracks(trackIds: [id], startIndex: 0, shuffle: false),
    playContext: (type, id) => api.playContext(contextType: type, contextId: id, shuffle: false),
    resume: () => api.resumePlayback(autoplay: true),
    fadeIn: player.fadeIn,
    setVolume: player.setUserVolume,
    playing: player.snapshots.map((s) => s.playing).distinct(),
    normalVolume: player.snapshot.volume,
    settle: const Duration(seconds: 3),
  );
}
