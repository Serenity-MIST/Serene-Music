/// Sleep timer. The core owns the countdown and the player does the fade;
/// this only sends commands and reads the state from the player snapshot.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/bridge.dart' as api;
import '../player/player_providers.dart';

class SleepTimerState {
  const SleepTimerState({
    this.remaining,
    this.fading = false,
    this.endOfTrack = false,
  });

  final Duration? remaining;
  final bool fading;
  final bool endOfTrack;

  bool get active => remaining != null || endOfTrack;

  @override
  bool operator ==(Object other) =>
      other is SleepTimerState &&
      other.remaining == remaining &&
      other.fading == fading &&
      other.endOfTrack == endOfTrack;

  @override
  int get hashCode => Object.hash(remaining, fading, endOfTrack);
}

/// Current timer state, read from the snapshot.
final sleepTimerStateProvider = Provider<SleepTimerState>((ref) {
  final s = ref.watch(playerSnapshotProvider).value;
  if (s == null) return const SleepTimerState();
  return SleepTimerState(
    remaining: s.sleepRemaining,
    fading: s.sleepFading,
    endOfTrack: s.sleepEndOfTrack,
  );
});

class SleepTimerController {
  Future<void> start(int minutes, {int fadeSeconds = 30}) =>
      api.setSleepTimer(minutes: minutes, fadeSeconds: fadeSeconds);
  Future<void> endOfTrack() => api.setSleepTimerEndOfTrack();
  Future<void> cancel() => api.cancelSleepTimer();
}

final sleepTimerControllerProvider = Provider<SleepTimerController>(
  (ref) => SleepTimerController(),
);
