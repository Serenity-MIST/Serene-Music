/// Riverpod access to the player.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../desktop/desktop.dart';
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
  yield* isDesktop ? visibleChanges(player.snapshot, player.snapshots) : player.snapshots;
});

/// Every change as it comes, for what must follow the song closely (its lyrics).
/// Listen and act on what you need; showing each one costs a picture each.
final playerTicksProvider = Provider<Stream<PlayerSnapshot>>((ref) => ref.watch(serenePlayerProvider).snapshots);

/// [all] without the ones where only the place in the song moved within the same
/// second. The player tells its place many times a second, each time costs a whole
/// new picture of a PC window, and the clock and the line show seconds.
Stream<PlayerSnapshot> visibleChanges(PlayerSnapshot first, Stream<PlayerSnapshot> all) {
  var last = first;
  return all.where((s) {
    if (s.copyWith(position: last.position).sameAs(last) && s.position.inSeconds == last.position.inSeconds) return false;
    last = s;
    return true;
  });
}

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
