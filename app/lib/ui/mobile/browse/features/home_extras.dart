/// Backend and providers for the Home extras: pins, "On this day", snoozed songs and
/// star ratings. Every core call goes through [HomeExtrasBackend] so tests swap it for
/// a fake (override [homeExtrasBackendProvider]).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' as b;
import '../../../../core/state/library_changes_provider.dart' show libraryChangedProvider, likesChangedProvider, playsChangedProvider, todayProvider;
import '../../../../core/bridge/bridge.dart' show EntityType, HomePin, HomePinRef, MoodKind, OnThisDayItem, PinKind, Playlist, SmartRule, SnoozedTrack, Track;

class HomeExtrasBackend {
  const HomeExtrasBackend();
  Future<List<HomePin>> pins() => b.homePins();
  Future<void> pin(PinKind kind, String id) => b.pinToHome(kind: kind, id: id);
  Future<void> unpin(PinKind kind, String id) => b.unpinFromHome(kind: kind, id: id);
  Future<void> reorder(List<HomePinRef> order) => b.reorderHomePins(order: order);
  Future<List<OnThisDayItem>> onThisDay(int limit) => b.onThisDay(limit: limit);
  Future<void> snooze(String trackId, int days) => b.snoozeTrack(trackId: trackId, days: days);
  Future<void> unsnooze(String trackId) => b.unsnoozeTrack(trackId: trackId);
  Future<List<SnoozedTrack>> snoozed() => b.snoozedTracks();
  Future<int?> rating(String trackId) => b.rating(entityType: EntityType.track, id: trackId);
  Future<void> setRating(String trackId, int? stars) => b.setRating(entityType: EntityType.track, id: trackId, stars: stars);
Future<List<Track>> moodMix(MoodKind mood) => b.moodMix(mood: mood, limit: 30);  Future<List<Track>> genreMix(String genre) => b.genreMix(genre: genre, limit: 30);  Future<List<String>> skipped(String playlistId) => b.skippedInPlaylist(playlistId: playlistId);  Future<void> setSkipped(String playlistId, String trackId, bool skipped) =>      b.setSkippedInPlaylist(playlistId: playlistId, trackId: trackId, skipped: skipped);  Future<Playlist> createSmart(String name, List<SmartRule> rules) => b.createSmartPlaylist(name: name, rules: rules);  Future<void> updateSmart(String playlistId, List<SmartRule> rules) => b.updateSmartPlaylist(playlistId: playlistId, rules: rules);  Future<List<SmartRule>?> smartRules(String playlistId) => b.smartPlaylistRules(playlistId: playlistId);  Future<List<Track>> smartTracks(String playlistId) => b.smartPlaylistTracks(playlistId: playlistId);
}

final homeExtrasBackendProvider = Provider<HomeExtrasBackend>((_) => const HomeExtrasBackend());

/// The pinned things, in order.
final homePinsProvider = FutureProvider<List<HomePin>>((ref) {
  ref.watch(libraryChangedProvider);
  return ref.watch(homeExtrasBackendProvider).pins();
});

/// Songs played around today's date in earlier years.
final onThisDayProvider = FutureProvider<List<OnThisDayItem>>((ref) {
  ref.watch(todayProvider);
  ref.watch(libraryChangedProvider);
  return ref.watch(homeExtrasBackendProvider).onThisDay(8);
});

/// Songs snoozed right now.
final snoozedTracksProvider = FutureProvider<List<SnoozedTrack>>((ref) {
  ref.watch(libraryChangedProvider);
  return ref.watch(homeExtrasBackendProvider).snoozed();
});

/// A song's stars (1 to 5) or null.
final trackRatingProvider = FutureProvider.family<int?, String>((ref, id) {
  ref.watch(libraryChangedProvider);
  return ref.watch(homeExtrasBackendProvider).rating(id);
});

/// Ids of the songs set to be skipped in one playlist.
final skippedInPlaylistProvider = FutureProvider.family<Set<String>, String>((ref, id) async {
  ref.watch(libraryChangedProvider);
  return (await ref.watch(homeExtrasBackendProvider).skipped(id)).toSet();
});

/// The rules of a smart playlist, or null for an ordinary playlist (or when the core is not there).
final smartRulesProvider = FutureProvider.family<List<SmartRule>?, String>((ref, id) async {
  try {
    return await ref.watch(homeExtrasBackendProvider).smartRules(id);
  } catch (_) {
    return null;
  }
});

/// The songs a smart playlist holds right now.
final smartTracksProvider = FutureProvider.family<List<Track>, String>((ref, id) {
  ref.watch(libraryChangedProvider);
  ref.watch(likesChangedProvider);
  ref.watch(playsChangedProvider);
  return ref.watch(homeExtrasBackendProvider).smartTracks(id);
});
