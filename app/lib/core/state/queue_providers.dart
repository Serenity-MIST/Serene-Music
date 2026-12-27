/// Queue actions. The current queue itself comes from `playerSnapshotProvider`
/// (the player publishes every `QueueChanged`); this controller only sends
/// commands to the core and gives back the new queue state.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show QueueState, PlayContext, RepeatMode;
import '../player/player_providers.dart';
import '../player/player_types.dart';
import '../themes/theme_package.dart' show ThemeCue;
import '../../design/theme/effects.dart';

class QueueController {
  QueueController(this._ref);

  final Ref _ref;

  Future<QueueState> playTracks(
    List<String> trackIds, {
    int startIndex = 0,
    PlayContext? context,
    bool shuffle = false,
  }) {
    ThemeEffects.instance.came(ThemeCue.song);
    return api.playTracks(trackIds: trackIds, startIndex: startIndex, context: context, shuffle: shuffle);
  }

  Future<QueueState> playNext(List<String> trackIds) =>
      api.playNext(trackIds: trackIds);

  Future<QueueState> addToQueue(List<String> trackIds) =>
      api.addToQueue(trackIds: trackIds);

  Future<QueueState> removeFromQueue(String uid) =>
      api.removeFromQueue(uid: uid);

  Future<QueueState> moveInQueue(String uid, int toIndex) =>
      api.moveInQueue(uid: uid, toIndex: toIndex);

  Future<QueueState> setShuffle(bool on) => api.setShuffle(on_: on);

  Future<QueueState> setRepeat(RepeatMode mode) => api.setRepeat(mode: mode);

  Future<QueueState> clearUpcoming() => api.clearUpcoming();

  /// Next repeat mode when the user taps the repeat button: off, all, one.
  static RepeatMode nextRepeat(RepeatMode m) => switch (m) {
    RepeatMode.off => RepeatMode.all,
    RepeatMode.all => RepeatMode.one,
    RepeatMode.one => RepeatMode.off,
  };

  /// Latest snapshot (null until the player has published one).
  PlayerSnapshot? get snapshot => _ref.read(playerSnapshotProvider).value;
}

final queueControllerProvider = Provider<QueueController>(
  (ref) => QueueController(ref),
);

/// The current queue, from the player snapshot.
final currentQueueProvider = Provider<QueueState?>(
  (ref) => ref.watch(playerSnapshotProvider).value?.queue,
);
