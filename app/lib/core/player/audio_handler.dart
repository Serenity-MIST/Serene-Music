/// Bridges [SerenePlayer] to Android's media session (notification, lock
/// screen, headset buttons, Bluetooth controls) through audio_service.
library;

import 'dart:async';

import 'package:audio_service/audio_service.dart';

import '../bridge/bridge.dart';
import 'lockscreen_art.dart';
import 'player_types.dart';
import 'serene_player.dart';

class SereneAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  SereneAudioHandler(this._player) {
    _sub = _player.snapshots.listen(_onSnapshot);
    _onSnapshot(_player.snapshot);
    _watchLikes();
  }

  /// Likes made anywhere (Now Playing, a song menu) refresh the heart.
  void _watchLikes() {
    try {
      _likesSub = libraryChanges().listen((c) {
        if (c.kind == LibraryChangeKind.likes && c.trackId == _pubTrackId) {
          unawaited(_refreshLiked());
        }
      }, onError: (Object _) {});
    } catch (_) {
      // The core isn't up yet; the heart then only follows taps here.
    }
  }

  Future<void> _refreshLiked() async {
    final id = _pubTrackId;
    if (id == null) return;
    try {
      final liked = await isTrackLiked(trackId: id);
      if (id != _pubTrackId || liked == _liked) return;
      _liked = liked;
      playbackState.add(_toState(_player.snapshot));
    } catch (_) {}
  }

  /// Cover for the lock screen as a local file; replaces the link when ready.
  Future<void> _loadArt(Track track) async {
    final art = track.artworkUrl;
    if (art == null) return;
    final uri = await lockscreenArt(
      art,
      blur: _player.prefs.lockscreenCoverBlur,
    );
    if (uri == null || track.id != _pubTrackId) return;
    mediaItem.add(_toMediaItem(track, _pubDuration).copyWith(artUri: uri));
  }

  final SerenePlayer _player;
  late final StreamSubscription<PlayerSnapshot> _sub;
  StreamSubscription<dynamic>? _likesSub;

  /// Is the current song liked (drives the notification heart)?
  bool _liked = false;

  // What we last published, so we only push real changes (the position
  // stream fires many times a second).
  String? _pubTrackId;
  String? _pubArt;
  String? _pubTitle;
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
      _pubArt = track?.artworkUrl;
      _pubTitle = track?.title;
      _pubDuration = s.duration;
      mediaItem.add(track == null ? null : _toMediaItem(track, s.duration));
      if (track != null) {
        _liked = false;
        // Fresh switches (heart, blur) for the new song, then its heart and art.
        unawaited(_player.reloadPrefs().then((_) {
          unawaited(_refreshLiked());
          unawaited(_loadArt(track));
          playbackState.add(_toState(_player.snapshot));
        }));
      }
    } else if (track != null &&
        (track.artworkUrl != _pubArt || track.title != _pubTitle)) {
      // The core found a better cover or title for this song.
      _pubArt = track.artworkUrl;
      _pubTitle = track.title;
      mediaItem.add(_toMediaItem(track, s.duration));
      unawaited(_loadArt(track));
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
        if (_player.prefs.notifLikeButton) _likeControl(_liked),
        _stopControl,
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

  // Thin outline square instead of the plugin's solid one (same label and action).
  static final MediaControl _stopControl = MediaControl.stop.copyWith(
    androidIcon: 'drawable/ic_stop_outline',
  );

  static MediaControl _likeControl(bool liked) => MediaControl.custom(
    androidIcon: liked ? 'drawable/ic_notif_liked' : 'drawable/ic_notif_like',
    label: liked ? 'Liked' : 'Like',
    name: 'like',
  );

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
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name != 'like') return super.customAction(name, extras);
    final id = _pubTrackId;
    if (id == null) return null;
    final next = !_liked;
    // Show the new heart at once; undo it if the core says no.
    _liked = next;
    playbackState.add(_toState(_player.snapshot));
    try {
      await (next ? likeTrack(trackId: id) : unlikeTrack(trackId: id));
    } catch (_) {
      _liked = !next;
      playbackState.add(_toState(_player.snapshot));
    }
    return null;
  }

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
    await _likesSub?.cancel();
  }
}
