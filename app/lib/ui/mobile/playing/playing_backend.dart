/// Everything the Playing screens ask of the core, behind one overridable
/// provider so widget tests never touch the bridge.
library;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/bridge/bridge.dart'
    show Lyrics, QueueState, QueueView, RepeatMode, StreamCandidate, Track;
import 'package:serene_music/core/alarm/alarm.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/state/queue_providers.dart';
import 'package:serene_music/core/state/sleep_timer_provider.dart';
import 'package:serene_music/core/images/cover_image.dart' show sereneCoverImage;
import 'package:serene_music/design/design.dart';

import 'covers.dart';
export 'covers.dart' show CoverLook, lookFor;

/// Core calls used by the Playing screens.
abstract class PlayingBackend {
  Future<void> playPause();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(Duration position);
  Future<QueueState> setShuffle(bool on);
  Future<QueueState> setRepeat(RepeatMode mode);
  Future<bool> isLiked(String trackId);
  Future<void> setLiked(String trackId, bool liked);
  Future<bool> isDownloaded(String trackId);
  Future<Lyrics?> lyrics(String trackId);
  int? lyricsLineAt(Lyrics lyrics, Duration position);
  Future<QueueView> queueView();
  Future<void> moveInQueue(String uid, int toIndex);
  Future<void> removeFromQueue(String uid);
  Future<void> clearUpcoming();
  Future<List<StreamCandidate>> candidates(String trackId);
  Future<void> pickStream(String trackId, String pluginId, String sourceRef);
  Future<void> clearStreamPick(String trackId);
  Future<void> sleepStart(int minutes);
  Future<void> sleepEndOfTrack();
  Future<void> sleepCancel();

  /// Smart radio: a new queue seeded by this song.
  Future<void> startRadio(String trackId);

  /// Source names and health by plugin id (Switch source sheet).
  Future<Map<String, SourceInfo>> sourceInfo();

  /// Car mode shortcuts.
  Future<void> playRecent();
  Future<void> playLiked();
  Future<void> playDailyMix();

  /// Wake-up alarm (Android, this phone only).
  Future<({DateTime at, String label})?> nextAlarm();
  Future<void> scheduleAlarm(DateTime at);
  Future<void> cancelAlarm();

  /// Device-only settings, stored as JSON text (alarm days, volume, fade, song).
  Future<String?> deviceSetting(String key);
  Future<void> setDeviceSetting(String key, String valueJson);
}

/// A source's display name and health, for the Switch source sheet.
class SourceInfo {
  const SourceInfo(this.name, this.health);
  final String name;
  final api.HealthStatus health;
}

class CorePlayingBackend implements PlayingBackend {
  CorePlayingBackend(this._ref);
  final Ref _ref;

  QueueController get _q => _ref.read(queueControllerProvider);
  SleepTimerController get _s => _ref.read(sleepTimerControllerProvider);

  @override
  Future<void> playPause() => _ref.read(serenePlayerProvider).playPause();
  @override
  Future<void> next() => _ref.read(serenePlayerProvider).next();
  @override
  Future<void> previous() => _ref.read(serenePlayerProvider).previous();
  @override
  Future<void> seek(Duration position) =>
      _ref.read(serenePlayerProvider).seek(position);
  @override
  Future<QueueState> setShuffle(bool on) => _q.setShuffle(on);
  @override
  Future<QueueState> setRepeat(RepeatMode mode) => _q.setRepeat(mode);
  @override
  Future<bool> isLiked(String trackId) => api.isTrackLiked(trackId: trackId);
  @override
  Future<void> setLiked(String trackId, bool liked) =>
      liked ? api.likeTrack(trackId: trackId) : api.unlikeTrack(trackId: trackId);
  @override
  Future<bool> isDownloaded(String trackId) =>
      api.isDownloaded(trackId: trackId);
  @override
  Future<Lyrics?> lyrics(String trackId) => api.lyricsForTrack(trackId: trackId);
  @override
  int? lyricsLineAt(Lyrics lyrics, Duration position) => api.lyricsLineAt(
    lines: lyrics.synced,
    positionMs: position.inMilliseconds,
  );
  @override
  Future<QueueView> queueView() => api.queueView(limit: 100);
  @override
  Future<void> moveInQueue(String uid, int toIndex) =>
      _q.moveInQueue(uid, toIndex);
  @override
  Future<void> removeFromQueue(String uid) => _q.removeFromQueue(uid);
  @override
  Future<void> clearUpcoming() => _q.clearUpcoming();
  @override
  Future<List<StreamCandidate>> candidates(String trackId) =>
      api.streamCandidates(trackId: trackId);
  @override
  Future<void> pickStream(String trackId, String pluginId, String sourceRef) =>
      api.pickStream(trackId: trackId, pluginId: pluginId, sourceRef: sourceRef);
  @override
  Future<void> clearStreamPick(String trackId) =>
      api.clearStreamPick(trackId: trackId);
  @override
  Future<void> sleepStart(int minutes) async {
    // Fade length comes from Settings › Playback (device setting
    // `sleep_fade_seconds`, written by the you/ screens); 30 s if unset.
    int fade = 30;
    try {
      final raw = await api.getDeviceSetting(key: 'sleep_fade_seconds');
      fade = int.tryParse((raw ?? '').replaceAll('"', '')) ?? 30;
    } catch (_) {}
    return _s.start(minutes, fadeSeconds: fade);
  }
  @override
  Future<void> sleepEndOfTrack() => _s.endOfTrack();
  @override
  Future<void> sleepCancel() => _s.cancel();
  @override
  Future<void> startRadio(String trackId) => api.startRadio(seedKind: api.RadioSeedKind.track, seedId: trackId);

  @override
  Future<Map<String, SourceInfo>> sourceInfo() async {
    final plugins = await api.installedPlugins();
    final health = {for (final h in await api.sourceHealth()) h.pluginId: h.status};
    return {
      for (final p in plugins) p.id: SourceInfo(p.name, health[p.id] ?? api.HealthStatus.unknown),
    };
  }

  @override
  Future<void> playRecent() async {
    final r = await api.recentlyPlayed(limit: 1);
    if (r.isEmpty) return;
    await api.playContext(contextType: r.first.contextType, contextId: r.first.contextId, shuffle: false);
  }

  @override
  Future<void> playLiked() async {
    await api.playContext(contextType: api.ContextType.liked, contextId: '', shuffle: false);
  }

  @override
  Future<void> playDailyMix() async {
    final m = await api.dailyMixes(force: false);
    if (m.isEmpty) return;
    await api.playContext(contextType: api.ContextType.mix, contextId: m.first.id, shuffle: false);
  }

  SereneAlarm get _alarm => _ref.read(sereneAlarmProvider);
  @override
  Future<({DateTime at, String label})?> nextAlarm() => _alarm.next();
  @override
  Future<void> scheduleAlarm(DateTime at) => _alarm.schedule(at);
  @override
  Future<void> cancelAlarm() => _alarm.cancel();

  @override
  Future<String?> deviceSetting(String key) => api.getDeviceSetting(key: key);
  @override
  Future<void> setDeviceSetting(String key, String valueJson) =>
      api.setDeviceSetting(key: key, valueJson: valueJson);
}

final playingBackendProvider = Provider<PlayingBackend>(
  (ref) => CorePlayingBackend(ref),
);

/// Liked state of one track (invalidate after toggling).
final trackLikedProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(playingBackendProvider).isLiked(id),
);

final trackDownloadedProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) => ref.watch(playingBackendProvider).isDownloaded(id),
);

final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, String>(
  (ref, id) => ref.watch(playingBackendProvider).lyrics(id),
);

final candidatesProvider =
    FutureProvider.autoDispose<List<StreamCandidate>>((ref) async {
  final id = ref.watch(playerSnapshotProvider).value?.track?.id;
  if (id == null) return const [];
  return ref.watch(playingBackendProvider).candidates(id);
});

/// Queue with song details; re-read when the snapshot's queue changes.
final queueViewProvider = FutureProvider.autoDispose<QueueView>((ref) {
  ref.watch(playerSnapshotProvider.select((s) => s.value?.queue));
  return ref.watch(playingBackendProvider).queueView();
});

/// Placeholder cover gradient for a track (no art or while loading).
Gradient coverGradientFor(Track t) => lookFor(t).gradient;

/// Tint for the screen, taken from the cover.
Color tintFor(Track? t) => t == null ? SereneColors.tint : lookFor(t).tint;

/// Network artwork; null for none or a made-up `cover://` demo cover.
ImageProvider? coverImageFor(Track t) {
  final u = t.artworkUrl;
  if (u == null || u.isEmpty || u.startsWith('cover://')) return null;
  return sereneCoverImage(u);
}

String formatClock(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  final m = s ~/ 60;
  final r = (s % 60).toString().padLeft(2, '0');
  if (m >= 60) return '${m ~/ 60}:${(m % 60).toString().padLeft(2, '0')}:$r';
  return '$m:$r';
}

/// The painted placeholder cover for a track (design system `SereneCover`).
SereneCover coverPaintFor(Track? t) => lookFor(t).cover;
