/// Bridges [SerenePlayer] to Android's media session (notification, lock
/// screen, headset buttons, Bluetooth controls) through audio_service.
library;

import '../../diagnostics/app_log.dart';
import 'dart:async';
import 'dart:io' show Platform;

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';

import '../bridge/bridge.dart';
import '../car/auto_browse.dart';
import '../device/device_links.dart' show appLog;
import 'focus_policy.dart';
import 'lockscreen_art.dart';
import 'player_prefs.dart';
import 'player_types.dart';
import 'serene_player.dart';

DateTime? _lastPlayingAt;

/// Call with every player snapshot so we know when Serene last made sound.
void notePlaying(bool playing) {
  if (playing) _lastPlayingAt = DateTime.now();
}

/// Is another app playing music? While Serene itself is not playing (and
/// not just stopped), an active music stream is someone else's. False off
/// Android.
Future<bool> otherMusicActive(SerenePlayer player) async {
  if (player.snapshot.playing || !Platform.isAndroid) return false;
  try {
    return isOtherMusic(
      musicActive: await AndroidAudioManager().isMusicActive(),
      lastPlayedAt: _lastPlayingAt,
      now: DateTime.now(),
    );
  } catch (_) {
    return false;
  }
}

class SereneAudioHandler extends BaseAudioHandler
    with QueueHandler, SeekHandler {
  SereneAudioHandler(this._player) {
    _sub = _player.snapshots.listen(_onSnapshot);
    _prefsSub = _player.prefsChanges.listen(_onPrefsChanged);
    _appliedPrefs = _player.prefs;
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
      _republish();
    } catch (_) {}
  }

  /// Cover for the lock screen as a local file (from the saved covers when it
  /// is there). Only ever a file: audio_service would download a link by
  /// itself, past our cover cache, and log an error for each try offline.
  Future<void> _loadArt(Track track) async {
    final art = track.artworkUrl;
    if (art == null) return;
    final blur = _player.prefs.lockscreenCoverBlur;
    final uri = await lockscreenArt(art, blur: blur);
    // Another song, cover or blur choice came meanwhile: that one's load wins.
    if (uri == null || track.id != _pubTrackId || art != _pubArt) return;
    if (blur != _player.prefs.lockscreenCoverBlur) return;
    _localArt = uri;
    mediaItem.add(_toMediaItem(track, _pubDuration, uri));
  }

  /// The current song's cover file, once [_loadArt] has made it. Later updates
  /// (the song's real length) keep it.
  Uri? _localArt;

  /// The same state again with a new heart. Not while the session is let go:
  /// that would take the media button back from the app that is playing.
  void _republish() {
    final s = _player.snapshot;
    if (!shouldPublishState(released: _released, playing: s.playing)) return;
    playbackState.add(_toState(s));
  }

  final SerenePlayer _player;
  late final StreamSubscription<PlayerSnapshot> _sub;
  StreamSubscription<dynamic>? _likesSub;
  late final StreamSubscription<PlayerPrefs> _prefsSub;

  /// The prefs the notification and lock screen were last built with.
  late PlayerPrefs _appliedPrefs;

  /// Settings changed the heart or the blur: show it now, not at the next song.
  void _onPrefsChanged(PlayerPrefs now) {
    final d = notificationPrefsDelta(_appliedPrefs, now);
    _appliedPrefs = now;
    if (!d.any) return;
    final track = _player.snapshot.track;
    if (d.likeButtonChanged) _republish();
    if (d.coverBlurChanged && track != null && track.id == _pubTrackId) {
      unawaited(_loadArt(track));
    }
  }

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
    notePlaying(s.playing);
    final track = s.track;

    if (track?.id != _pubTrackId) {
      _pubTrackId = track?.id;
      _pubArt = track?.artworkUrl;
      _localArt = null;
      _pubTitle = track?.title;
      _pubDuration = s.duration;
      mediaItem.add(track == null ? null : _toMediaItem(track, s.duration));
      if (track != null) {
        _liked = false;
        // Fresh switches (heart, blur) for the new song, then its heart and art.
        unawaited(_player.reloadPrefs().then((_) {
          unawaited(_refreshLiked());
          unawaited(_loadArt(track));
          _republish();
        }));
      }
    } else if (track != null &&
        (track.artworkUrl != _pubArt || track.title != _pubTitle)) {
      // The core found a better cover or title for this song.
      if (track.artworkUrl != _pubArt) _localArt = null;
      _pubArt = track.artworkUrl;
      _pubTitle = track.title;
      mediaItem.add(_toMediaItem(track, s.duration, _localArt));
      unawaited(_loadArt(track));
    } else if (track != null &&
        s.duration != null &&
        s.duration != _pubDuration) {
      // The real length from the player beats the catalogue's guess.
      _pubDuration = s.duration;
      mediaItem.add(_toMediaItem(track, s.duration, _localArt));
    }
    if (!identical(s.queue, _pubQueue)) {
      _pubQueue = s.queue;
      unawaited(_publishQueue(s.queue));
    }

    // Position the notification would show by now if nothing changed.
    final expected = _pubPlaying == true
        ? _pubPosition + DateTime.now().difference(_pubAt)
        : _pubPosition;
    final jumped = (s.position - expected).abs() > const Duration(seconds: 1);
    if (s.playing) _released = false;
    if (!shouldPublishState(released: _released, playing: s.playing)) return;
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

  /// True after [releaseMediaButton] until Serene plays again.
  bool _released = false;

  /// Publish an idle state so Android drops the media session and the car's
  /// buttons go to whoever is playing. The queue and song stay in the app;
  /// the next play publishes ready/playing again and the session comes back.
  void releaseMediaButton() {
    if (_released) return;
    _released = true;
    _pubPlaying = null; // so the next real state is always published
    playbackState.add(
      PlaybackState(
        processingState: AudioProcessingState.idle,
        playing: false,
        controls: const [],
      ),
    );
  }

  /// Start from a car or headset button only if nobody else is playing.
  Future<void> _playIfFree(String from) async {
    if (!mayStartAutomatically(
      otherMusicActive: await otherMusicActive(_player),
    )) {
      appLog('[focus] $from play ignored: another app is playing');
      return;
    }
    await _player.play();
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

  static MediaItem _toMediaItem(Track t, [Duration? playing, Uri? art]) {
    return MediaItem(
      id: t.id,
      title: t.title,
      artist: t.artistDisplay,
      album: t.albumTitle,
      duration:
          playing ??
          (t.durationMs == null ? null : Duration(milliseconds: t.durationMs!)),
      artUri: art,
    );
  }

  /// Songs of the queue the system and the car are given: this one and what
  /// comes after it.
  static const _queueShown = 100;

  /// Where the published queue starts in the real one.
  int _queueFrom = 0;

  /// The queue only knows song ids: the names are looked up first, so a car
  /// never shows codes.
  Future<void> _publishQueue(QueueState? q) async {
    if (q == null || q.items.isEmpty) {
      queue.add(const []);
      return;
    }
    try {
      final view = await queueView(limit: _queueShown);
      if (!identical(q, _pubQueue)) return; // a newer one is on its way
      final songs = [?view.current, ...view.upcoming];
      final titles = {for (final e in songs) e.uid: e.track};
      _queueFrom = q.index;
      queue.add([
        for (final i in q.items.skip(q.index).take(songs.length))
          switch (titles[i.uid]) {
            final t? => _toMediaItem(t),
            null => MediaItem(id: i.trackId, title: 'Song'),
          },
      ]);
    } catch (_) {
      // The last list stays.
    }
  }

  // --- controls ------------------------------------------------------------

  // Every command from the car, a headset, the notification or the lock screen is logged.
  static void _button(String what) => AppLog.line('media-button', what);

  @override
  Future<void> play() {
    // A tap on the notification, lock screen, widget or tile: a person asks, so it plays,
    // also over another app. Car and headset buttons come in through [click].
    _button('play');
    return _player.play();
  }

  @override
  Future<void> pause() {
    _button('pause');
    return _player.pause();
  }

  @override
  Future<void> seek(Duration position) {
    _button('seek to ${position.inSeconds} s');
    return _player.seek(position);
  }

  @override
  Future<void> skipToNext() {
    _button('next');
    return _player.next();
  }

  @override
  Future<void> skipToPrevious() {
    _button('previous');
    return _player.previous();
  }

  @override
  Future<void> skipToQueueItem(int index) => _player.skipTo(_queueFrom + index);

  @override
  Future<dynamic> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name != 'like') return super.customAction(name, extras);
    final id = _pubTrackId;
    if (id == null) return null;
    final next = !_liked;
    // Show the new heart at once; undo it if the core says no.
    _liked = next;
    _republish();
    try {
      await (next ? likeTrack(trackId: id) : unlikeTrack(trackId: id));
    } catch (_) {
      if (id == _pubTrackId) {
        _liked = !next;
        _republish();
      }
    }
    return null;
  }

  @override
  Future<void> stop() async {
    _button('stop');
    await _player.stop();
    await super.stop();
    // Stay gone until the next play: a like or a late event would otherwise
    // bring the notification back.
    if (!_player.snapshot.playing) {
      _released = true;
      _pubPlaying = null;
    }
  }

  // --- Android Auto: lists, taps and spoken searches ------------------------

  final AutoBrowser _auto = AutoBrowser();

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) => _auto.children(parentMediaId);

  @override
  Future<MediaItem?> getMediaItem(String mediaId) async => _auto.item(mediaId);

  @override
  Future<List<MediaItem>> search(String query, [Map<String, dynamic>? extras]) => _auto.search(query);

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async {
    _button('a song or list chosen in the car');
    try {
      if (!await _auto.play(mediaId)) _button('nothing to play there');
    } catch (e) {
      _button('that could not play: ${e.runtimeType}');
    }
  }

  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) async {
    _button('a spoken search');
    try {
      if (!await _auto.playFromSearch(query)) _button('the spoken search found nothing');
    } catch (e) {
      _button('the spoken search could not play: ${e.runtimeType}');
    }
  }

  // --- headset button: 1 click = play/pause, 2 = next, 3 = previous ----------

  final ClickEcho _echo = ClickEcho();
  int _clicks = 0;
  Timer? _clickTimer;

  @override
  Future<void> click([MediaButton button = MediaButton.media]) async {
    switch (button) {
      case MediaButton.media:
        if (_echo.isEcho(DateTime.now())) {
          _button('headset/car button click sent twice, counted once');
          return;
        }
        _button('headset/car button click');
        _clicks++;
        _clickTimer?.cancel();
        _clickTimer = Timer(const Duration(milliseconds: 450), () {
          final n = _clicks;
          _clicks = 0;
          if (n == 1) {
            if (_player.snapshot.playing) {
              _player.pause();
            } else {
              unawaited(_playIfFree('headset click'));
            }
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
    await _prefsSub.cancel();
    await _likesSub?.cancel();
  }
}
