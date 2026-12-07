/// Riverpod access to the player.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'player_types.dart';
import 'serene_player.dart';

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
