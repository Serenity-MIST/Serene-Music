/// Wake-up alarm settings, kept on this phone (device settings, never synced),
/// and the platform alarm that rings at the next time.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/alarm/alarm.dart';
import '../../../core/bridge/bridge.dart' as api;
import 'you_backend.dart';

class AlarmSettings {
  const AlarmSettings({this.on = false, this.minutes = 7 * 60, this.days = const {1, 2, 3, 4, 5}, this.songId, this.fade = true, this.volume = 0.7});

  final bool on;

  /// Minutes after midnight.
  final int minutes;

  /// 1 = Monday ... 7 = Sunday. Empty means "next time it is that time, once".
  final Set<int> days;

  /// Song to wake up to; null means the last queue.
  final String? songId;
  final bool fade;
  final double volume;

  AlarmSettings copyWith({bool? on, int? minutes, Set<int>? days, Object? songId = _keep, bool? fade, double? volume}) => AlarmSettings(
    on: on ?? this.on,
    minutes: minutes ?? this.minutes,
    days: days ?? this.days,
    songId: identical(songId, _keep) ? this.songId : songId as String?,
    fade: fade ?? this.fade,
    volume: volume ?? this.volume,
  );
}

const Object _keep = Object();

String clockText(int minutes) => '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

/// The next moment the alarm rings after [now], or null when no day is picked
/// and ... never (an alarm with no days rings once, at the next [minutes]).
DateTime nextRing(DateTime now, AlarmSettings s) {
  for (var d = 0; d <= 7; d++) {
    final day = DateTime(now.year, now.month, now.day + d);
    final at = DateTime(day.year, day.month, day.day, s.minutes ~/ 60, s.minutes % 60);
    if (at.isAfter(now) && (s.days.isEmpty || s.days.contains(at.weekday))) return at;
  }
  return DateTime(now.year, now.month, now.day + 1, s.minutes ~/ 60, s.minutes % 60);
}

/// "9 h 46 min", "2 d 3 h", "less than a minute".
String ringsInText(Duration d) {
  final mins = (d.inSeconds / 60).ceil();
  if (mins < 1) return 'less than a minute';
  if (mins < 60) return '$mins min';
  if (mins < 24 * 60) return '${mins ~/ 60} h ${mins % 60} min';
  return '${mins ~/ (24 * 60)} d ${(mins % (24 * 60)) ~/ 60} h';
}

String daysText(Set<int> days) {
  if (days.length == 7) return 'every day';
  if (days.isEmpty) return 'once';
  if (days.length == 5 && !days.contains(6) && !days.contains(7)) return 'weekdays';
  if (days.length == 2 && days.containsAll([6, 7])) return 'weekends';
  const n = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return (days.toList()..sort()).map((d) => n[d - 1]).join(', ');
}

/// Replaceable clock, so screenshots and tests can fix "now".
final alarmNowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

const _kOn = 'alarm_on', _kTime = 'alarm_time', _kDays = 'alarm_days', _kSong = 'alarm_song', _kFade = 'alarm_fade', _kVolume = 'alarm_volume';

class AlarmNotifier extends AsyncNotifier<AlarmSettings> {
  YouBackend get _b => ref.read(youBackendProvider);

  @override
  Future<AlarmSettings> build() async {
    final b = ref.watch(youBackendProvider);
    Future<dynamic> get(String k) async {
      final raw = await b.getDeviceSetting(k);
      if (raw == null) return null;
      try {
        return jsonDecode(raw);
      } catch (_) {
        return null;
      }
    }

    final time = await get(_kTime);
    final days = await get(_kDays);
    final minutes = time is String && time.contains(':') ? (int.tryParse(time.split(':')[0]) ?? 7) * 60 + (int.tryParse(time.split(':')[1]) ?? 0) : 7 * 60;
    return AlarmSettings(
      on: (await get(_kOn)) == true,
      minutes: minutes,
      days: days is List ? {for (final d in days) if (d is int && d >= 1 && d <= 7) d} : const {1, 2, 3, 4, 5},
      songId: (await get(_kSong)) as String?,
      fade: (await get(_kFade)) != false,
      volume: ((await get(_kVolume)) as num?)?.toDouble().clamp(0.0, 1.0) ?? 0.7,
    );
  }

  /// Saves [next], then sets or cancels the platform alarm. Returns an error
  /// message for the page to show, or null.
  Future<String?> save(AlarmSettings next) async {
    state = AsyncData(next);
    final b = _b;
    await b.setDeviceSetting(_kOn, jsonEncode(next.on));
    await b.setDeviceSetting(_kTime, jsonEncode(clockText(next.minutes)));
    await b.setDeviceSetting(_kDays, jsonEncode(next.days.toList()..sort()));
    await b.setDeviceSetting(_kSong, jsonEncode(next.songId));
    await b.setDeviceSetting(_kFade, jsonEncode(next.fade));
    await b.setDeviceSetting(_kVolume, jsonEncode(next.volume));
    return _apply(next);
  }

  /// Looks at the alarm again when the app is opened: one that Android no longer holds (an
  /// update, "force stop") is set anew, and one meant to ring once is off after it rang.
  Future<void> check() async {
    try {
      final s = await future;
      if (!s.on) return;
      final set = await ref.read(sereneAlarmProvider).next();
      if (!identical(state.value, s)) return; // changed meanwhile
      if (s.days.isEmpty && set == null) {
        state = AsyncData(s.copyWith(on: false));
        await _b.setDeviceSetting(_kOn, 'false');
      } else if (s.days.isNotEmpty && set?.at != nextRing(ref.read(alarmNowProvider)(), s)) {
        await _apply(s);
      }
    } catch (e) {
      debugPrint('alarm check failed: $e');
    }
  }

  Future<String?> _apply(AlarmSettings s) async {
    final alarm = ref.read(sereneAlarmProvider);
    try {
      if (!s.on) {
        await alarm.cancel();
        return null;
      }
      final song = s.songId == null ? null : (await _trackOf(s.songId!))?.title;
      // Switched off or changed while the song's name was looked up: that save decides.
      if (!identical(state.value, s)) return null;
      await alarm.schedule(nextRing(ref.read(alarmNowProvider)(), s), label: song ?? 'Serene alarm', minutes: s.minutes, days: s.days);
      return null;
    } on AlarmPermissionException catch (e) {
      // The phone refuses exact alarms: leave it off rather than pretend.
      final off = s.copyWith(on: false);
      state = AsyncData(off);
      await _b.setDeviceSetting(_kOn, 'false');
      return e.message;
    } catch (e) {
      // No platform side (tests, desktop): the settings are saved, nothing rings.
      debugPrint('alarm schedule failed: $e');
      return null;
    }
  }

  Future<api.Track?> _trackOf(String id) => _b.getTrack(id);
}

final alarmProvider = AsyncNotifierProvider<AlarmNotifier, AlarmSettings>(AlarmNotifier.new);

/// The song the alarm wakes you with.
final alarmSongProvider = FutureProvider.autoDispose.family<api.Track?, String?>((ref, id) async {
  if (id == null) return null;
  return ref.watch(youBackendProvider).getTrack(id);
});
