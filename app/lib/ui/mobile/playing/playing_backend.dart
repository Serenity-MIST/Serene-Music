/// Everything the Playing screens ask of the core, behind one overridable
/// provider so widget tests never touch the bridge.
library;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:serene_music/core/state/downloads_changed.dart' show followDownloads;
import 'package:serene_music/core/state/library_changes_provider.dart' show likesChangedProvider;
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/bridge/bridge.dart'
    show Lyrics, QueueState, QueueView, RepeatMode, StreamCandidate, Track, WrongSong;
import 'package:serene_music/core/alarm/alarm.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/state/queue_providers.dart';
import 'package:serene_music/core/state/sleep_timer_provider.dart';
import 'package:serene_music/core/images/cover_image.dart' show sereneCoverImage;
import 'package:serene_music/design/design.dart';

import '../../../core/themes/theme_package.dart' show ThemeCue;
import '../../../design/theme/effects.dart';
import '../browse/data.dart' show playRecentItem;
import 'covers.dart';
export 'covers.dart' show CoverLook, lookFor;

/// A shortcut had nothing to play; [why] is for the person.
class NothingToPlay implements Exception {
  const NothingToPlay(this.why);
  final String why;
}

/// Core calls used by the Playing screens.
abstract class PlayingBackend {
  /// A finger touched this song's row: get it ready (see `track_preparer.dart`).
  void prepareTrack(String trackId);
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

  /// Undo of a removal that is already done: the song goes back to [index].
  Future<void> putBackInQueue(String trackId, int index);

  /// Go straight to the song at [index] of the queue.
  Future<void> skipTo(int index);
  Future<void> clearUpcoming();

  /// Songs to add to the end of the queue.
  Future<void> addToQueue(List<String> trackIds);

  /// Play the current song [n] more times, then move on (null or 0 = off).
  Future<void> setRepeatCount(int? n);

  /// How many more times the song playing now plays; null when that is off.
  Future<int?> repeatsLeft();

  /// What smart radio would add after the queue, without adding it (empty when off).
  Future<List<Track>> suggestedAfterQueue({int limit = 0});
  Future<List<StreamCandidate>> candidates(String trackId);
  Future<void> pickStream(String trackId, String pluginId, String sourceRef);
  Future<void> clearStreamPick(String trackId);

  /// "Wrong song": never use the upload this song plays from again.
  Future<WrongSong> wrongSong(String trackId);
  Future<void> undoWrongSong(WrongSong done);

  /// How many uploads are marked as wrong for a song, and forgetting them all.
  Future<int> wrongSongCount(String trackId);
  Future<void> forgetWrongSongs(String trackId);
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

  /// True while the player waits on the same song for the network to return.
  ValueListenable<bool> get waitingForNetwork;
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

  @override
  ValueListenable<bool> get waitingForNetwork => _ref.read(serenePlayerProvider).waitingForNetwork;

  QueueController get _q => _ref.read(queueControllerProvider);
  SleepTimerController get _s => _ref.read(sleepTimerControllerProvider);

  @override
  void prepareTrack(String trackId) => _ref.read(trackPreparerProvider).touch(trackId);
  @override
  Future<void> playPause() {
    ThemeEffects.instance.came(_ref.read(playerSnapshotProvider).value?.playing ?? false ? ThemeCue.pause : ThemeCue.play);
    return _ref.read(serenePlayerProvider).playPause();
  }
  @override
  Future<void> next() {
    ThemeEffects.instance.came(ThemeCue.next);
    return _ref.read(serenePlayerProvider).next();
  }
  @override
  Future<void> previous() {
    ThemeEffects.instance.came(ThemeCue.prev);
    return _ref.read(serenePlayerProvider).previous();
  }
  @override
  Future<void> seek(Duration position) =>
      _ref.read(serenePlayerProvider).seek(position);
  @override
  Future<QueueState> setShuffle(bool on) {
    ThemeEffects.instance.came(ThemeCue.shuffle);
    return _q.setShuffle(on);
  }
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
  Future<Lyrics?> lyrics(String trackId) => api.lyricsWithLocal(trackId: trackId);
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
  Future<void> putBackInQueue(String trackId, int index) async {
    final q = await _q.addToQueue([trackId]);
    if (index < q.items.length - 1) await _q.moveInQueue(q.items.last.uid, index);
  }
  @override
  Future<void> skipTo(int index) => _ref.read(serenePlayerProvider).skipTo(index);
  @override
  Future<void> clearUpcoming() => _q.clearUpcoming();
  @override
  Future<void> addToQueue(List<String> trackIds) async {
    await _q.addToQueue(trackIds);
  }
  @override
  Future<void> setRepeatCount(int? n) => api.setRepeatCount(n: n);
  @override
  Future<int?> repeatsLeft() => api.repeatsLeft();
  @override
  Future<List<Track>> suggestedAfterQueue({int limit = 0}) => api.suggestedAfterQueue(limit: limit);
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
  Future<WrongSong> wrongSong(String trackId) => api.wrongSong(trackId: trackId);
  @override
  Future<void> undoWrongSong(WrongSong done) => api.undoWrongSong(done: done);
  @override
  Future<int> wrongSongCount(String trackId) => api.wrongSongCount(trackId: trackId);
  @override
  Future<void> forgetWrongSongs(String trackId) => api.forgetWrongSongs(trackId: trackId);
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
    final r = await api.recentlyPlayed(limit: 8);
    if (r.isEmpty) throw const NothingToPlay('Nothing played yet.');
    for (final item in r) {
      try {
        return await playRecentItem(item);
      } catch (_) {
        if (item == r.last) rethrow;
      }
    }
  }

  @override
  Future<void> playLiked() async {
    await api.playContext(contextType: api.ContextType.liked, contextId: '', shuffle: false);
  }

  @override
  Future<void> playDailyMix() async {
    final m = await api.dailyMixes(force: false);
    if (m.isEmpty) throw const NothingToPlay('No mixes yet. They build up as you listen.');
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
  (ref, id) {
    ref.watch(likesChangedProvider);
    return ref.watch(playingBackendProvider).isLiked(id);
  },
);

final trackDownloadedProvider = FutureProvider.autoDispose.family<bool, String>(
  (ref, id) {
    final backend = ref.watch(playingBackendProvider);
    return followDownloads(ref, () => backend.isDownloaded(id));
  },
);

final lyricsProvider = FutureProvider.autoDispose.family<Lyrics?, String>(
  (ref, id) => ref.watch(playingBackendProvider).lyrics(id),
);

/// The versions of one song the sources have.
final candidatesProvider = FutureProvider.autoDispose.family<List<StreamCandidate>, String>(
  (ref, trackId) => ref.watch(playingBackendProvider).candidates(trackId),
);

/// How many uploads are marked as wrong for one song.
final wrongSongCountProvider = FutureProvider.autoDispose.family<int, String>(
  (ref, trackId) => ref.watch(playingBackendProvider).wrongSongCount(trackId),
);

/// Queue with song details; re-read when the snapshot's queue changes.
final queueViewProvider = FutureProvider.autoDispose<QueueView>((ref) {
  ref.watch(playerSnapshotProvider.select((s) => s.value?.queue));
  return ref.watch(playingBackendProvider).queueView();
});

/// What smart radio would add after the queue (the queue page's "Suggested"
/// preview). Re-read when the queue changes; empty when "keep playing similar" is off.
final suggestedAfterQueueProvider = FutureProvider.autoDispose<List<Track>>((ref) {
  ref.watch(playerSnapshotProvider.select((s) => s.value?.queue));
  return ref.watch(playingBackendProvider).suggestedAfterQueue(limit: 0);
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

/// A time the natural way ("3:07"); kept for older callers, same as `sereneDuration`.
String formatClock(Duration d) => sereneDuration(d);

/// The painted placeholder cover for a track (design system `SereneCover`).
SereneCover coverPaintFor(Track? t) => lookFor(t).cover;

/// "After N songs" sleep timer, kept in the app (the core has no call for it).
/// [toGo] is how many more songs have to start; when the last one starts the
/// core's end-of-song timer is switched on, so it stops when that song ends.
class SleepSongs {
  const SleepSongs({required this.total, required this.toGo});
  final int total;
  final int toGo;

  @override
  bool operator ==(Object other) => other is SleepSongs && other.total == total && other.toGo == toGo;
  @override
  int get hashCode => Object.hash(total, toGo);
}

class SleepSongsNotifier extends Notifier<SleepSongs?> {
  String? _last;

  @override
  SleepSongs? build() {
    ref.listen<String?>(playerSnapshotProvider.select((s) => s.value?.track?.id), (_, id) {
      final cur = state;
      if (cur == null || id == null || id == _last) return;
      _last = id;
      final left = cur.toGo - 1;
      if (left <= 0) {
        state = null;
        ref.read(playingBackendProvider).sleepEndOfTrack();
      } else {
        state = SleepSongs(total: cur.total, toGo: left);
      }
    });
    return null;
  }

  /// The song playing now counts as the first of [songs].
  void start(int songs) {
    _last = ref.read(playerSnapshotProvider).value?.track?.id;
    state = SleepSongs(total: songs, toGo: songs - 1);
  }

  void clear() => state = null;
}

/// Lives for the whole app, so it keeps counting while the sheet is closed.
final sleepSongsProvider = NotifierProvider<SleepSongsNotifier, SleepSongs?>(SleepSongsNotifier.new);

/// The words shown while the player waits for the network (never the raw core message).
const waitingForNetworkText = 'Waiting for connection…';

/// True while playback waits for the network. Wraps the player's flag so tests can override it.
final waitingForNetworkProvider = Provider<ValueListenable<bool>>(
  (ref) => ref.watch(playingBackendProvider).waitingForNetwork,
);

/// Rebuilds [builder] whenever the waiting-for-network flag changes.
class WaitingForNetwork extends ConsumerWidget {
  const WaitingForNetwork({super.key, required this.builder});
  final Widget Function(BuildContext context, bool waiting) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ValueListenableBuilder<bool>(
        valueListenable: ref.watch(waitingForNetworkProvider),
        builder: (context, waiting, _) => builder(context, waiting),
      );
}
