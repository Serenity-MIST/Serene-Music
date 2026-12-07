/// Bridges [SerenePlayer] to Android's media session (notification, lock
/// screen, headset buttons, Bluetooth controls) through audio_service.
library;

import 'dart:async';

import 'package:audio_service/audio_service.dart';

import '../bridge/bridge.dart';
import 'player_types.dart';
import 'serene_player.dart';

class SereneAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  SereneAudioHandler(this._player) {
    _sub = _player.snapshots.listen(_onSnapshot);
    _onSnapshot(_player.snapshot);
  }

  final SerenePlayer _player;
  late final StreamSubscription<PlayerSnapshot> _sub;

  // What we last published, so we only push real changes (the position
  // stream fires many times a second).
  String? _pubTrackId;
  Object? _pubQueue;
  bool? _pubPlaying;
  bool? _pubBuffering;
  Duration _pubPosition = Duration.zero;
  Duration? _pubDuration;
  DateTime _pubAt = DateTime.now();

  void _onSnapshot(PlayerSnapshot s) {
    final track = s.track;

    if (track?.id != _pubTrackId) {
      _pubTrackId = track?.id;
      _pubDuration = s.duration;
      mediaItem.add(track == null ? null : _toMediaItem(track, s.duration));
    } else if (track != null &&
        s.duration != null &&
        s.duration != _pubDuration) {
      // The real length from the player beats the catalogue's guess.
      _pubDuration = s.duration;
      mediaItem.add(_toMediaItem(track, s.duration));
    }
    if (!identical(s.queue, _pubQueue)) {
      _pubQueue = s.queue;
      queue.add(_toQueue(s.queue, track));
    }

    // Position the notification would show by now if nothing changed.
    final expected = _pubPlaying == true
        ? _pubPosition + DateTime.now().difference(_pubAt)
        : _pubPosition;
    final jumped = (s.position - expected).abs() > const Duration(seconds: 1);
    if (s.playing != _pubPlaying ||
        s.buffering != _pubBuffering ||
        jumped ||
        track?.id != mediaItem.value?.id) {
      _pubPlaying = s.playing;
      _pubBuffering = s.buffering;
      _pubPosition = s.position;
      _pubAt = DateTime.now();
      playbackState.add(_toState(s));
    }
  }

  PlaybackState _toState(PlayerSnapshot s) {
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        s.playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        MediaControl.stop,
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: s.track == null
          ? AudioProcessingState.idle
          : (s.buffering
                ? AudioProcessingState.buffering
                : AudioProcessingState.ready),
      playing: s.playing,
      updatePosition: s.position < Duration.zero ? Duration.zero : s.position,
      bufferedPosition: s.position < Duration.zero ? Duration.zero : s.position,
      speed: 1.0,
    );
  }

  static MediaItem _toMediaItem(Track t, [Duration? playing]) {
    final art = t.artworkUrl;
    return MediaItem(
      id: t.id,
      title: t.title,
      artist: t.artistDisplay,
      album: t.albumTitle,
      duration:
          playing ??
          (t.durationMs == null ? null : Duration(milliseconds: t.durationMs!)),
      artUri: art == null ? null : Uri.tryParse(art),
    );
  }

  /// The queue only knows track ids, so only the current song has details.
  static List<MediaItem> _toQueue(QueueState? q, Track? current) {
    if (q == null) return const [];
    return [
      for (final item in q.items)
        if (current != null && item.trackId == current.id)
          _toMediaItem(current)
        else
          MediaItem(id: item.trackId, title: item.trackId),
    ];
  }

  // --- controls ------------------------------------------------------------

  @override
  Future<void> play() => _player.play();

  @override
  Future<void> pause() => _player.pause();

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> skipToNext() => _player.next();

  @override
  Future<void> skipToPrevious() => _player.previous();

  @override
  Future<void> skipToQueueItem(int index) => _player.skipTo(index);

  @override
  Future<void> stop() async {
    await _player.stop();
    await super.stop();
  }

  // --- headset button: 1 click = play/pause, 2 = next, 3 = previous ----------

  int _clicks = 0;
  Timer? _clickTimer;

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        _clicks++;
        _clickTimer?.cancel();
        _clickTimer = Timer(const Duration(milliseconds: 450), () {
          final n = _clicks;
          _clicks = 0;
          if (n == 1) {
            _player.playPause();
          } else if (n == 2) {
            _player.next();
          } else if (n >= 3) {
            _player.previous();
          }
        });
      case MediaButton.next:
        await skipToNext();
      case MediaButton.previous:
        await skipToPrevious();
    }
  }

  Future<void> dispose() async {
    _clickTimer?.cancel();
    await _sub.cancel();
  }
}
