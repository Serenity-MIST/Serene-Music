/// Live library changes from the core, so screens refresh by themselves.
///
/// The core sends `plays` after every saved listen and `mixes` after it
/// rebuilds the made-for-you mixes (a few seconds after a play, and at start).
/// `likes` follows a like or unlike, and `profile` a name or picture change.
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

int _synced = 0;

/// Counts syncs that brought changes from another device (the change's `tables`
/// lists which). Watch it in any provider that shows synced data: library,
/// playlists, pins, Home, Profile, Stats, Recap and the sources list.
final syncedChangedProvider = Provider<int>((ref) {
  final change = ref.watch(libraryChangesProvider).value;
  if (change != null && change.kind == api.LibraryChangeKind.synced) _synced++;
  return _synced;
});

int _likes = 0;
int _profile = 0;

/// Counts like/unlike changes since the app started (from anywhere). Watch
/// it to refresh a heart: Now Playing, the media notification, Liked Songs.
/// The change's `trackId` says which song.
final likesChangedProvider = Provider<int>((ref) {
  final change = ref.watch(libraryChangesProvider).value;
  if (change != null && change.kind == api.LibraryChangeKind.likes) _likes++;
  return _likes;
});

/// Counts display-name / picture changes (set here or pulled from the
/// account at sign-in). Watch it to refresh the Profile header and Settings.
final profileChangedProvider = Provider<int>((ref) {
  final change = ref.watch(libraryChangesProvider).value;
  if (change != null && change.kind == api.LibraryChangeKind.profile) {
    _profile++;
  }
  return _profile;
});
