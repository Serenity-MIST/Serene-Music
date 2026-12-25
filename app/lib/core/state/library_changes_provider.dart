/// Live library changes from the core, so screens refresh by themselves.
///
/// The core sends `plays` after every saved listen and `mixes` after it
/// rebuilds the made-for-you mixes (a few seconds after a play, and at start).
/// `library` follows any other change made here.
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

import 'dart:async' show Timer;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/bridge.dart' as api;

/// One shared subscription to the core's change stream (after `initCore`).
final libraryChangesProvider = StreamProvider<api.LibraryChange>(
  (ref) => api.libraryChanges(),
);

/// How many changes of each kind came since the app started. Fed by every single
/// change: it listens past the screens, so nothing is missed while they are hidden,
/// and several changes at once all count.
class _ChangeCounts extends Notifier<Map<api.LibraryChangeKind, int>> {
  @override
  Map<api.LibraryChangeKind, int> build() {
    final sub = ref.container.listen(libraryChangesProvider, (_, next) {
      final change = next.value;
      if (change == null || change.seq == _last) return;
      _last = change.seq;
      state = {...state, change.kind: (state[change.kind] ?? 0) + 1};
    });
    ref.onDispose(sub.close);
    return const {};
  }

  BigInt? _last;
}

final _countsProvider = NotifierProvider<_ChangeCounts, Map<api.LibraryChangeKind, int>>(_ChangeCounts.new);

Provider<int> _count(api.LibraryChangeKind kind) =>
    Provider<int>((ref) => ref.watch(_countsProvider.select((c) => c[kind] ?? 0)));

/// Counts saved plays since the app started (0 until the first one).
/// Watch it to refresh: Stats, Profile, Recap, Recently played, This week.
final playsChangedProvider = _count(api.LibraryChangeKind.plays);

/// Counts mix rebuilds since the app started. Watch it to refresh Home's
/// "Made for you" and any mix screen.
final mixesChangedProvider = _count(api.LibraryChangeKind.mixes);

/// Counts syncs that brought changes from another device (the change's `tables`
/// lists which). Only for what must not be read again after a change made here
/// (album and artist pages); everything else watches [libraryChangedProvider].
final syncedChangedProvider = _count(api.LibraryChangeKind.synced);

/// Counts like/unlike changes since the app started (from anywhere). Watch
/// it to refresh a heart: Now Playing, the media notification, Liked Songs.
/// The change's `trackId` says which song.
final likesChangedProvider = _count(api.LibraryChangeKind.likes);

/// Counts display-name / picture changes (set here or pulled from the
/// account at sign-in). Watch it to refresh the Profile header and Settings.
final profileChangedProvider = _count(api.LibraryChangeKind.profile);

/// Goes up when anything saved changed, here or on another device. Watch it in any
/// provider that shows it: library, playlists, pins, stars, hidden songs, sources.
final libraryChangedProvider = Provider<int>(
  (ref) => ref.watch(_countsProvider.select((c) => (c[api.LibraryChangeKind.library_] ?? 0) + (c[api.LibraryChangeKind.synced] ?? 0))),
);

/// Changes at midnight. Watch it in what depends on the date ("On this day").
final todayProvider = Provider<DateTime>((ref) {
  final now = DateTime.now();
  final t = Timer(DateTime(now.year, now.month, now.day + 1).difference(now) + const Duration(seconds: 1), ref.invalidateSelf);
  ref.onDispose(t.cancel);
  return DateTime(now.year, now.month, now.day);
});
