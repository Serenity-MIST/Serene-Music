/// Live library changes from the core, so screens refresh by themselves.
///
/// The core sends `plays` after every saved listen and `mixes` after it
/// rebuilds the made-for-you mixes (a few seconds after a play, and at start).
///
/// To refresh a screen's data, watch the matching counter inside its
/// provider; the provider then re-runs on every change:
///
/// ```dart
/// final statsProvider = FutureProvider((ref) {
///   ref.watch(playsChangedProvider); // re-run after each saved play
///   return api.statsSummary(period: ...);
/// });
/// ```
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/bridge.dart' as api;

/// One shared subscription to the core's change stream (after `initCore`).
final libraryChangesProvider = StreamProvider<api.LibraryChange>(
  (ref) => api.libraryChanges(),
);

int _plays = 0;
int _mixes = 0;

/// Counts saved plays since the app started (0 until the first one).
/// Watch it to refresh: Stats, Profile, Recap, Recently played, This week.
final playsChangedProvider = Provider<int>((ref) {
  final change = ref.watch(libraryChangesProvider).value;
  if (change != null && change.kind == api.LibraryChangeKind.plays) _plays++;
  return _plays;
});

/// Counts mix rebuilds since the app started. Watch it to refresh Home's
/// "Made for you" and any mix screen.
final mixesChangedProvider = Provider<int>((ref) {
  final change = ref.watch(libraryChangesProvider).value;
  if (change != null && change.kind == api.LibraryChangeKind.mixes) _mixes++;
  return _mixes;
});
