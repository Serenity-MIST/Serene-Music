/// The Rust "moments" calls behind one overridable provider, and the providers
/// the screens read. None of them retries by itself.
library;

import 'dart:async';

import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/state/library_changes_provider.dart' show playsChangedProvider;
import '../../../core/bridge/bridge.dart' as api;
import 'core_hooks.dart';

class MomentsBackend {
  const MomentsBackend();
  Future<api.SongSet> justPlay({required bool driving, required int limit}) => api.justPlay(driving: driving, limit: limit);
  Future<api.SongSet> momentMix(api.MomentKind moment, int limit) => api.momentMix(moment: moment, limit: limit);
  Future<List<api.TimeMonth>> timeMachineMonths() => api.timeMachineMonths();
  Future<api.SongSet> timeMachine(int year, int month, int limit) => api.timeMachine(year: year, month: month, limit: limit);
  Future<api.SongSet> forgottenFavourites(int limit) => api.forgottenFavourites(limit: limit);
  Future<api.SongSet> tripSet(int minutes) => api.tripSet(minutes: minutes);
  Future<api.SongSet> energySet(double level, int limit) => api.energySet(level: level, limit: limit);
  Future<String> steer(api.SteerKind kind) => api.steer(kind: kind);
  Future<void> steerEnergy(double level) => api.steerEnergy(level: level);
  Future<void> suggestLess(String trackId) => api.suggestLess(trackId: trackId);
  Future<String?> whySuggested(String trackId) => api.whySuggested(trackId: trackId);
  Future<List<api.MemoryHit>> findByMemory(String text, int limit) => api.findByMemory(text: text, limit: limit);
  Future<int?> goodPartStart(String trackId) async => (await api.goodPartStart(trackId: trackId))?.toInt();
  Future<void> alwaysPlayFull(String trackId, bool on) => api.alwaysPlayFull(trackId: trackId, on_: on);
  Future<bool> playsFull(String trackId) => api.playsFull(trackId: trackId);
  Future<List<api.DayScore>> playbackScores(int days) => api.playbackScores(days: days);
  Future<api.NightlyReport?> lastNightly() => api.lastNightly();
}

final momentsBackendProvider = Provider<MomentsBackend>((_) => const MomentsBackend());

/// Songs in a set asked for by the screens.
const momentLimit = 30;

/// The clock; tests override it.
final momentsClockProvider = Provider<DateTime Function()>((_) => DateTime.now);

api.MomentKind momentFor(DateTime now, {bool driving = false}) {
  if (driving) return api.MomentKind.driving;
  final h = now.hour;
  if (h >= 5 && h < 11) return api.MomentKind.morning;
  if (h >= 11 && h < 17) return api.MomentKind.day;
  if (h >= 17 && h < 22) return api.MomentKind.evening;
  return api.MomentKind.night;
}

String momentLabel(api.MomentKind m) => switch (m) {
  api.MomentKind.morning => 'Morning',
  api.MomentKind.day => 'Daytime',
  api.MomentKind.evening => 'Evening',
  api.MomentKind.night => 'Night',
  api.MomentKind.driving => 'Driving',
};

Future<bool> isDriving(Ref ref) async {
  try {
    return await ref.watch(carDevicesProvider).inCar();
  } catch (_) {
    return false;
  }
}

Duration? _noRetry(int count, Object error) => null;

/// What the big Play button will play now, and whether this is for the car.
final justPlayProvider = FutureProvider.autoDispose<api.SongSet>((ref) async {
  ref.watch(currentMomentKindProvider);
  final driving = await isDriving(ref);
  return ref.watch(momentsBackendProvider).justPlay(driving: driving, limit: momentLimit);
}, retry: _noRetry);

/// Which moment of the day it is. Looks at the clock every minute, and at once
/// when Serene comes back on screen.
final currentMomentKindProvider = NotifierProvider.autoDispose<CurrentMoment, api.MomentKind>(CurrentMoment.new);

class CurrentMoment extends Notifier<api.MomentKind> {
  @override
  api.MomentKind build() {
    void look() => state = momentFor(ref.read(momentsClockProvider)());
    final every = Timer.periodic(const Duration(minutes: 1), (_) => look());
    final back = AppLifecycleListener(onResume: look);
    ref.onDispose(() {
      every.cancel();
      back.dispose();
    });
    return momentFor(ref.watch(momentsClockProvider)());
  }
}

/// The mix for this moment of the day (or for driving).
final currentMomentProvider = FutureProvider.autoDispose<(api.MomentKind, api.SongSet)>((ref) async {
  final now = ref.watch(currentMomentKindProvider);
  final kind = await isDriving(ref) ? api.MomentKind.driving : now;
  return (kind, await ref.watch(momentsBackendProvider).momentMix(kind, momentLimit));
}, retry: _noRetry);

final timeMonthsProvider = FutureProvider.autoDispose<List<api.TimeMonth>>(
  (ref) {
    ref.watch(playsChangedProvider);
    return ref.watch(momentsBackendProvider).timeMachineMonths();
  },
  retry: _noRetry,
);

final playbackScoresProvider = FutureProvider.autoDispose<List<api.DayScore>>(
  (ref) {
    ref.watch(playsChangedProvider);
    return ref.watch(momentsBackendProvider).playbackScores(14);
  },
  retry: _noRetry,
);

final lastNightlyProvider = FutureProvider.autoDispose<api.NightlyReport?>(
  (ref) => ref.watch(momentsBackendProvider).lastNightly(),
  retry: _noRetry,
);

/// Where the playing song started for this person, when later than 0:00.
/// Whether a song always starts at 0:00 because the person asked for it.
final playsFullProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(momentsBackendProvider).playsFull(id),
  retry: _noRetry,
);

final goodPartProvider = FutureProvider.autoDispose.family<int?, String>(
  (ref, id) async {
    final ms = await ref.watch(momentsBackendProvider).goodPartStart(id);
    return ms != null && ms > 0 ? ms : null;
  },
  retry: _noRetry,
);
