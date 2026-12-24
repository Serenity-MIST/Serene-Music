/// Shared types between the player (`serene_player.dart`), the Riverpod state
/// and the test screen. Written by the App bridge main chat; builders code
/// against this file and don't change its shape without asking.
library;

import '../bridge/bridge.dart';

/// Where the player should really load a stream from. The test screen uses
/// this to swap the fake api's `https://stream.example.com/...` links for
/// generated test tones. Return null to use the stream as it is.
typedef StreamOverride =
    Future<({String url, Map<String, String> headers})?> Function(
      ResolvedStream stream,
    );

/// Everything the UI needs about playback, in one immutable value.
class PlayerSnapshot {
  const PlayerSnapshot({
    this.track,
    this.queue,
    this.position = Duration.zero,
    this.duration,
    this.playing = false,
    this.buffering = false,
    this.preloadedTrackId,
    this.sleepRemaining,
    this.sleepFading = false,
    this.sleepEndOfTrack = false,
    this.lastError,
    this.volume = 1.0,
  });

  /// The song playing now (from the last `NowPlaying`).
  final Track? track;

  /// The queue (from the last `QueueChanged` or queue call).
  final QueueState? queue;
  final Duration position;
  final Duration? duration;
  final bool playing;
  final bool buffering;

  /// Track id of the next song already loaded for gapless play, if any.
  final String? preloadedTrackId;

  /// Time left on a minutes sleep timer; null = no minutes timer.
  final Duration? sleepRemaining;

  /// In the sleep timer's fade-out window.
  final bool sleepFading;

  /// Sleep timer set to stop at the end of this song.
  final bool sleepEndOfTrack;

  /// Last error message from the core or the player.
  final String? lastError;

  /// The volume the player is using now (0..1), after normalisation and fade.
  final double volume;

  /// Nothing differs, the place in the song included.
  bool sameAs(PlayerSnapshot o) =>
      identical(track, o.track) &&
      identical(queue, o.queue) &&
      position == o.position &&
      duration == o.duration &&
      playing == o.playing &&
      buffering == o.buffering &&
      preloadedTrackId == o.preloadedTrackId &&
      sleepRemaining?.inSeconds == o.sleepRemaining?.inSeconds &&
      sleepFading == o.sleepFading &&
      sleepEndOfTrack == o.sleepEndOfTrack &&
      lastError == o.lastError &&
      volume == o.volume;

  PlayerSnapshot copyWith({
    Track? Function()? track,
    QueueState? Function()? queue,
    Duration? position,
    Duration? Function()? duration,
    bool? playing,
    bool? buffering,
    String? Function()? preloadedTrackId,
    Duration? Function()? sleepRemaining,
    bool? sleepFading,
    bool? sleepEndOfTrack,
    String? Function()? lastError,
    double? volume,
  }) {
    return PlayerSnapshot(
      track: track != null ? track() : this.track,
      queue: queue != null ? queue() : this.queue,
      position: position ?? this.position,
      duration: duration != null ? duration() : this.duration,
      playing: playing ?? this.playing,
      buffering: buffering ?? this.buffering,
      preloadedTrackId: preloadedTrackId != null
          ? preloadedTrackId()
          : this.preloadedTrackId,
      sleepRemaining: sleepRemaining != null
          ? sleepRemaining()
          : this.sleepRemaining,
      sleepFading: sleepFading ?? this.sleepFading,
      sleepEndOfTrack: sleepEndOfTrack ?? this.sleepEndOfTrack,
      lastError: lastError != null ? lastError() : this.lastError,
      volume: volume ?? this.volume,
    );
  }
}
