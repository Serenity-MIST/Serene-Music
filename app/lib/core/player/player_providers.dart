/// Riverpod access to the player.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'player_types.dart';
import 'serene_player.dart';
import 'track_preparer.dart';

/// The one player. `main` overrides this with the instance from
/// `startPlayerCore()`.
final serenePlayerProvider = Provider<SerenePlayer>(
  (ref) => throw UnimplementedError('override in main'),
);

/// Live playback state, seeded with the current snapshot so listeners never
/// wait for the first change.
final playerSnapshotProvider = StreamProvider<PlayerSnapshot>((ref) async* {
  final player = ref.watch(serenePlayerProvider);
  yield player.snapshot;
  yield* player.snapshots;
});

/// Gets a song ready when a finger touches its row (see `track_preparer.dart`)
/// and notes the touch time so the player can log tap to sound.
final trackPreparerProvider = Provider<TrackPreparer>((ref) {
  final player = ref.watch(serenePlayerProvider);
  final preparer = TrackPreparer(
    currentId: () => player.snapshot.track?.id,
    preloadedId: () => player.snapshot.preloadedTrackId,
  );
  player.tapClock = preparer.taps;
  return preparer;
});
