/// The Flutter player: media_kit as the clock, the Rust core as the brain.
///
/// The core owns the queue and sends events (`playbackEvents`). This class
/// loads what it is told, plays it gaplessly and reports back with
/// `reportPlayerState` (every ~5 s while playing and on every change).
library;

import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'package:media_kit/media_kit.dart' as mk;

import '../bridge/bridge.dart' as core;
import '../bridge/bridge.dart' hide Playlist;
import 'player_math.dart';
import 'player_types.dart';

class SerenePlayer {
  SerenePlayer._(this._player);

  /// Creates the player and subscribes to the core's playback events.
  /// `MediaKit.ensureInitialized()` must already have been called (bootstrap).
  static Future<SerenePlayer> create({mk.Player? player}) async {
    final p = SerenePlayer._(player ?? mk.Player());
    await p._init();
    return p;
  }

  final mk.Player _player;
  final GaplessBook _book = GaplessBook();
  final StreamController<PlayerSnapshot> _snapshots =
      StreamController<PlayerSnapshot>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];
  Timer? _reportTimer;
  bool _disposed = false;

  PlayerSnapshot _snap = const PlayerSnapshot();

  /// Replaces the stream's url/headers before it is opened (test tones).
  StreamOverride? streamOverride;

  // --- volume inputs -------------------------------------------------------
  double _userVolume = 1.0;
  AudioSettings? _audio;
  double? _currentLufs;
  double _sleepFade = 1.0;
  int? _sleepWindowMs;
  double _fadeIn = 1.0;
  bool _ducked = false;
  Timer? _fadeInTimer;

  // --- bookkeeping ---------------------------------------------------------
  ({Track track, ResolvedStream stream})? _preloaded;
  Duration _lastPosition = Duration.zero;
  Duration? _lastDuration;
  bool _endedReported = false;

  // --- failed streams ------------------------------------------------------
  /// A failure was already reported for the stream now loaded.
  bool _failureReported = false;

  /// A song whose stream broke part-way while media_kit moved on to the
  /// preloaded entry: the core sends a new stream for it.
  ({String id, Duration position})? _recovering;

  /// Fires when a stream that should be playing stays at 0:00.
  Timer? _stuckTimer;

  /// When the current load was opened (start-time measurements).
  DateTime? _openedAt;
  Duration _watchFrom = Duration.zero;

  /// No sound this long after opening (while meant to play) = failed stream.
  static const _stuckAfter = Duration(seconds: 20);

  /// A song that "ends" more than this before its end broke part-way.
  static const _earlyEndMargin = Duration(seconds: 10);

  /// Core events are handled one at a time, in order.
  Future<void> _eventChain = Future<void>.value();

  PlayerSnapshot get snapshot => _snap;
  Stream<PlayerSnapshot> get snapshots => _snapshots.stream;

  // ===========================================================================
  // Setup
  // ===========================================================================

  Future<void> _init() async {
    final platform = _player.platform;
    if (platform is mk.NativePlayer) {
      // Gapless: let mpv open the next playlist entry before this one ends.
      await platform.setProperty('gapless-audio', 'yes');
      await platform.setProperty('prefetch-playlist', 'yes');
    }
    final s = _player.stream;
    _subs.add(
      s.position.listen((p) {
        _lastPosition = p;
        if (_openedAt != null && p > _watchFrom + const Duration(milliseconds: 500)) {
          final ms = DateTime.now().difference(_openedAt!).inMilliseconds;
          _openedAt = null;
          _stuckTimer?.cancel();
          // Read with: adb logcat -s flutter (the core's part: -s serene).
          _timing('first sound $ms ms after the stream was opened');
        }
        _emit(_snap.copyWith(position: p));
      }),
    );
    _subs.add(
      s.duration.listen((d) {
        if (d > Duration.zero) {
          _lastDuration = d;
          _emit(_snap.copyWith(duration: () => d));
        }
      }),
    );
    _subs.add(s.playing.listen(_onPlaying));
    _subs.add(s.buffering.listen((b) => _emit(_snap.copyWith(buffering: b))));
    _subs.add(
      s.completed.listen((c) {
        if (c) _onCompleted();
      }),
    );
    _subs.add(
      s.playlist.listen((pl) {
        _onIndexChanged(pl.index);
      }),
    );
    _subs.add(s.error.listen(_onPlayerError));
    _subs.add(
      core.playbackEvents().listen(
        (u) => _eventChain = _eventChain
            .then((_) => _handle(u))
            .catchError(
              (Object e) => _emit(_snap.copyWith(lastError: () => '$e')),
            ),
      ),
    );
  }

  void _emit(PlayerSnapshot s) {
    _snap = s;
    if (!_disposed && !_snapshots.isClosed) _snapshots.add(s);
  }

  // ===========================================================================
  // Player callbacks
  // ===========================================================================

  void _onPlaying(bool playing) {
    _emit(_snap.copyWith(playing: playing));
    _reportTimer?.cancel();
    if (playing) {
      _reportTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _report(PlayerStatus.playing),
      );
    }
    if (_book.currentId != null) {
      _report(playing ? PlayerStatus.playing : PlayerStatus.paused);
    }
  }

  void _onCompleted() {
    // With a preloaded entry media_kit moves on by itself (handled by the
    // index change); `completed` means the last entry finished.
    if (_book.currentId == null || _endedReported) return;
    // A preloaded next entry means media_kit moves on by itself and the
    // index change reports the end; reporting here too would skip twice.
    if (_book.preloadedId != null) return;
    // "Completed" long before the end: the stream failed or broke (a link
    // that expired while paused, a server that hung up). Ask the core for
    // another stream instead of skipping the song.
    if (_endedEarly()) {
      _reportFailure('stream ended early');
      return;
    }
    _endedReported = true;
    _report(PlayerStatus.ended, position: _lastDuration ?? _lastPosition);
  }

  bool _endedEarly() {
    final d = _lastDuration;
    if (d == null || d <= _earlyEndMargin * 2) return false;
    return _lastPosition < d - _earlyEndMargin;
  }

  /// The loaded stream can't be played: the core tries another source (or
  /// the next song) and answers with `StreamRefreshed` / `NowPlaying`.
  void _reportFailure(String why, {Duration? position}) {
    if (_failureReported || _book.currentId == null) return;
    _failureReported = true;
    _stuckTimer?.cancel();
    _timing('stream failed ($why), asking the core for another');
    _report(PlayerStatus.error, position: position ?? _lastPosition);
  }

  /// Start watching for a stream that stays silent.
  void _watchForStuck({Duration from = Duration.zero}) {
    _stuckTimer?.cancel();
    _openedAt = DateTime.now();
    _watchFrom = from;
    final id = _book.currentId;
    _stuckTimer = Timer(_stuckAfter, () {
      if (_disposed || _book.currentId != id) return;
      if (_lastPosition < from + const Duration(milliseconds: 500)) {
        _reportFailure('no sound after ${_stuckAfter.inSeconds} s');
      }
    });
  }

  void _onIndexChanged(int index) {
    final oldId = _book.currentId;
    final early = _endedEarly();
    final oldPosition = _lastPosition;
    final adv = _book.onIndexChanged(index);
    if (adv == null) return;
    if (early && oldId != null && !_failureReported) {
      // The stream broke part-way (often while paused) and media_kit jumped
      // to the preloaded song. That is not the end of the song: get a new
      // stream for it and reload it where it stopped.
      _recovering = (id: oldId, position: oldPosition);
      _failureReported = true;
      _timing('stream broke at $oldPosition, reloading the song');
      _reportFor(PlayerStatus.error, position: oldPosition, duration: _lastDuration);
      return;
    }
    // The next song started by itself: the old one ended.
    _reportFor(
      PlayerStatus.ended,
      position: _lastDuration ?? _lastPosition,
      duration: _lastDuration,
    );
    final next = _preloaded;
    _preloaded = null;
    _currentLufs = next?.stream.loudnessLufs;
    _lastPosition = Duration.zero;
    _lastDuration = null;
    _endedReported = false;
    _emit(
      _snap.copyWith(
        position: Duration.zero,
        duration: () => null,
        preloadedTrackId: () => null,
      ),
    );
    _applyVolume();
  }

  void _onPlayerError(String message) {
    if (message.isEmpty) return;
    _emit(_snap.copyWith(lastError: () => message));
    _reportFailure('player error: $message');
  }

  // ===========================================================================
  // Reporting to the core
  // ===========================================================================

  void _report(PlayerStatus status, {Duration? position}) =>
      _reportFor(status, position: position, duration: _snap.duration);

  void _reportFor(
    PlayerStatus status, {
    Duration? position,
    Duration? duration,
  }) {
    if (_disposed) return;
    final pos = position ?? _snap.position;
    core
        .reportPlayerState(
          status: status,
          positionMs: pos.inMilliseconds,
          durationMs: duration?.inMilliseconds,
        )
        .catchError((Object e) {
          _emit(_snap.copyWith(lastError: () => '$e'));
        });
  }

  // ===========================================================================
  // Core events
  // ===========================================================================

  Future<void> _handle(PlaybackUpdate u) async {
    switch (u.kind) {
      case PlaybackUpdateKind.nowPlaying:
        await _onNowPlaying(u);
      case PlaybackUpdateKind.preload:
        await _onPreload(u);
      case PlaybackUpdateKind.streamRefreshed:
        await _onStreamRefreshed(u);
      case PlaybackUpdateKind.sleepTimer:
        _onSleepTimer(u);
      case PlaybackUpdateKind.pause:
        await _player.pause();
      case PlaybackUpdateKind.queueEnded:
        await _stopInternal();
      case PlaybackUpdateKind.queueChanged:
        _emit(_snap.copyWith(queue: () => u.queue));
      case PlaybackUpdateKind.error:
        _emit(_snap.copyWith(lastError: () => u.message));
    }
  }

  Future<mk.Media> _mediaFor(ResolvedStream s, {Duration? start}) async {
    var url = s.url;
    var headers = s.headers;
    final o = await streamOverride?.call(s);
    if (o != null) {
      url = o.url;
      headers = o.headers;
    }
    return mk.Media(
      url,
      httpHeaders: headers.isEmpty ? null : headers,
      start: start,
    );
  }

  Future<void> _onNowPlaying(PlaybackUpdate u) async {
    final track = u.track;
    final stream = u.stream;
    if (track == null || stream == null) return;
    final pos = u.positionMs == null
        ? null
        : Duration(milliseconds: u.positionMs!);

    // Echo of a gapless advance: already playing, don't reload.
    if (_book.consumeAdvanceEcho(track.id)) {
      _currentLufs = stream.loudnessLufs;
      _emit(
        _snap.copyWith(
          track: () => track,
          duration: () => _snap.duration ?? _msToDuration(track.durationMs),
          lastError: () => null,
        ),
      );
      if (pos != null &&
          (pos - _snap.position).abs() > const Duration(seconds: 3)) {
        await _player.seek(pos);
      }
      _applyVolume();
      return;
    }

    final media = await _mediaFor(stream, start: pos);
    _book.reset(track.id);
    _preloaded = null;
    _endedReported = false;
    _failureReported = false;
    _recovering = null;
    _lastPosition = pos ?? Duration.zero;
    _lastDuration = _msToDuration(track.durationMs);
    _currentLufs = stream.loudnessLufs ?? track.loudnessLufs;
    _emit(
      _snap.copyWith(
        track: () => track,
        position: pos ?? Duration.zero,
        duration: () => _lastDuration,
        preloadedTrackId: () => null,
        lastError: () => null,
      ),
    );
    _applyVolume();
    await _player.open(mk.Playlist([media]), play: u.autoplay);
    if (u.autoplay) {
      _watchForStuck(from: pos ?? Duration.zero);
    } else {
      _stuckTimer?.cancel();
      _report(PlayerStatus.paused);
    }
  }

  Future<void> _onPreload(PlaybackUpdate u) async {
    final track = u.track;
    final stream = u.stream;
    if (track == null || stream == null) return;
    await _preload(track, stream, force: false);
  }

  Future<void> _preload(
    Track track,
    ResolvedStream stream, {
    required bool force,
  }) async {
    if (_book.currentId == null) return; // nothing loaded yet
    final plan = _book.planPreload(track.id, force: force);
    for (final i in plan.removeIndices) {
      await _player.remove(i);
    }
    if (plan.add) {
      await _player.add(await _mediaFor(stream));
      _preloaded = (track: track, stream: stream);
      _emit(_snap.copyWith(preloadedTrackId: () => track.id));
    }
  }

  Future<void> _onStreamRefreshed(PlaybackUpdate u) async {
    final stream = u.stream;
    if (stream == null) return;
    if (stream.trackId == _book.preloadedId && _preloaded != null) {
      // A link for the next song changed: replace the preloaded entry.
      await _preload(_preloaded!.track, stream, force: true);
      return;
    }
    final recovering = _recovering;
    final isRecovery =
        recovering != null && stream.trackId == recovering.id;
    if (stream.trackId != _book.currentId && !isRecovery) return;
    // After a failure the core says where to resume and whether to play.
    final failover = u.positionMs != null;
    final pos = isRecovery
        ? recovering.position
        : failover
        ? Duration(milliseconds: u.positionMs!)
        : _snap.position;
    final play = failover ? u.autoplay : _snap.playing;
    final keep = isRecovery ? null : _preloaded;
    final media = await _mediaFor(stream, start: pos);
    _book.reset(stream.trackId);
    _preloaded = null;
    _recovering = null;
    _failureReported = false;
    _endedReported = false;
    _lastPosition = pos;
    _currentLufs = stream.loudnessLufs ?? _currentLufs;
    _emit(
      _snap.copyWith(
        position: pos,
        preloadedTrackId: () => null,
        lastError: () => null,
      ),
    );
    await _player.open(mk.Playlist([media]), play: play);
    if (play) _watchForStuck(from: pos);
    if (keep != null) await _preload(keep.track, keep.stream, force: false);
    _applyVolume();
  }

  void _onSleepTimer(PlaybackUpdate u) {
    final ms = u.sleepRemainingMs;
    if (u.sleepFading && ms != null) {
      _sleepWindowMs ??=
          ms; // the window is the time left at the first fade event
      _sleepFade = sleepFadeFactor(remainingMs: ms, windowMs: _sleepWindowMs!);
    } else {
      _sleepWindowMs = null;
      _sleepFade = 1.0;
    }
    _emit(
      _snap.copyWith(
        sleepRemaining: () => ms == null ? null : Duration(milliseconds: ms),
        sleepFading: u.sleepFading,
        sleepEndOfTrack: u.sleepEndOfTrack,
      ),
    );
    _applyVolume();
  }

  Future<void> _stopInternal() async {
    _book.clear();
    _preloaded = null;
    _endedReported = true;
    await _player.stop();
    _emit(
      _snap.copyWith(
        playing: false,
        position: Duration.zero,
        preloadedTrackId: () => null,
      ),
    );
  }

  // ===========================================================================
  // Controls
  // ===========================================================================

  Future<void> play() async {
    if (_book.currentId == null) {
      // Nothing loaded (e.g. media button after a restart): restore the queue.
      await core.resumePlayback(autoplay: true);
      return;
    }
    await _player.play();
    // A link loaded paused may have expired meanwhile: watch for silence.
    _watchForStuck(from: _lastPosition);
  }

  Future<void> pause() {
    _stuckTimer?.cancel();
    _openedAt = null;
    return _player.pause();
  }

  Future<void> playPause() => _snap.playing ? pause() : play();

  Future<void> seek(Duration position) async {
    await _player.seek(position);
    _lastPosition = position;
    _emit(_snap.copyWith(position: position));
    _report(
      _snap.playing ? PlayerStatus.playing : PlayerStatus.paused,
      position: position,
    );
  }

  Future<void> next() async {
    await core.skipNext();
  }

  Future<void> previous() async {
    await core.skipPrevious(positionMs: _snap.position.inMilliseconds);
  }

  Future<void> skipTo(int index) async {
    await core.skipTo(index: index);
  }

  Future<void> stop() async {
    _report(PlayerStatus.paused);
    await _stopInternal();
  }

  // ===========================================================================
  // Volume and audio settings
  // ===========================================================================

  /// Applies normalisation, mono and balance from the app's audio settings.
  Future<void> applyAudioSettings(AudioSettings s) async {
    _audio = s;
    final platform = _player.platform;
    if (platform is mk.NativePlayer) {
      await platform.setProperty(
        'af',
        buildAudioFilter(mono: s.mono, balance: s.balance),
      );
    }
    _applyVolume();
  }

  /// The user's own volume, 0..1.
  Future<void> setUserVolume(double v) async {
    _userVolume = v.clamp(0.0, 1.0).toDouble();
    _applyVolume();
  }

  /// Another app asked us to lower the volume for a moment (duck).
  void setDucked(bool ducked) {
    _ducked = ducked;
    _applyVolume();
  }

  /// Ramps the volume from silence to normal over [d] (wake-up alarm).
  Future<void> fadeIn(Duration d) {
    _fadeInTimer?.cancel();
    if (d <= Duration.zero) {
      _fadeIn = 1.0;
      _applyVolume();
      return Future<void>.value();
    }
    final done = Completer<void>();
    const tick = Duration(milliseconds: 100);
    final started = DateTime.now();
    _fadeIn = 0.0;
    _applyVolume();
    _fadeInTimer = Timer.periodic(tick, (t) {
      final f =
          DateTime.now().difference(started).inMilliseconds / d.inMilliseconds;
      _fadeIn = f.clamp(0.0, 1.0).toDouble();
      _applyVolume();
      if (_fadeIn >= 1.0) {
        t.cancel();
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  void _applyVolume() {
    final gain = normalisationGain(
      lufs: _currentLufs,
      enabled: _audio?.normalisation ?? false,
    );
    final v = computeVolume(
      userVolume: _userVolume,
      normGain: gain,
      fadeFactor: _sleepFade * _fadeIn * (_ducked ? 0.3 : 1.0),
    );
    _emit(_snap.copyWith(volume: v));
    if (!_disposed) _player.setVolume(v * 100); // media_kit uses 0..100
  }

  Future<void> dispose() async {
    _disposed = true;
    _reportTimer?.cancel();
    _fadeInTimer?.cancel();
    _stuckTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _snapshots.close();
    await _player.dispose();
  }

  /// A start-time / fallback line, written next to the core's own log
  /// (`files/core-log.txt`), because some phones hide app logcat lines.
  static void _timing(String line) {
    final text = '[app] $line';
    debugPrintLine(text);
    getApplicationSupportDirectory()
        .then((dir) {
          final t = DateTime.now().toIso8601String().substring(11, 23);
          return File(
            '${dir.path}${Platform.pathSeparator}core-log.txt',
          ).writeAsString('$t $text\n', mode: FileMode.append);
        })
        .ignore();
  }

  static void debugPrintLine(String s) {
    assert(() {
      // ignore: avoid_print
      print(s);
      return true;
    }());
  }

  static Duration? _msToDuration(int? ms) =>
      ms == null ? null : Duration(milliseconds: ms);
}
