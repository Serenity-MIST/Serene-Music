/// The Flutter player: media_kit as the clock, the Rust core as the brain.
///
/// The core owns the queue and sends events (`playbackEvents`). This class
/// loads what it is told, plays it gaplessly and reports back with
/// `reportPlayerState` (every ~5 s while playing and on every change).
library;

import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'package:media_kit/media_kit.dart' as mk;

import '../bridge/bridge.dart' as core;
import '../bridge/bridge.dart' hide Playlist;
import '../device/device_links.dart' show appLog, networkDropRequests, publishAppMessage;
import 'network_wait.dart';
import 'player_math.dart';
import 'player_prefs.dart';
import 'player_types.dart';

class SerenePlayer {
  SerenePlayer._(this._player) {
    _recovery = PlaybackRecovery(
      hasTrack: () => _book.currentId != null,
      isLocal: () => isLocalUrl(_currentStream?.url),
      position: () => _lastPosition,
      wantsToPlay: () => _wantPlay,
      isOnline: _probeOnline,
      reportFailure: (why, position) => _reportFailure(why, position: position),
      retry: _retryPlayback,
      showMessage: publishAppMessage,
      log: (line) => appLog('[player] $line'),
    );
    _recovery.waiting.addListener(_onWaitingChanged);
  }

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

  // --- waiting for the connection ------------------------------------------
  late final PlaybackRecovery _recovery;

  /// True while the song waits for the connection (same song, same position,
  /// retrying). Playing can show a "waiting for connection" state from this.
  ValueListenable<bool> get waitingForNetwork => _recovery.waiting;

  /// The stream now loaded (what a retry or a local-file check looks at).
  ResolvedStream? _currentStream;

  /// What the person wants: playing (true) or paused. Errors don't change it.
  bool _wantPlay = false;

  /// A retry opened the song again and sound hasn't started yet.
  bool _openedForRetry = false;

  /// The song was just opened at [_watchFrom]: the position resets that open
  /// causes (back to 0) are not real.
  bool _awaitingFirstSound = false;

  // --- debug hook: pretend the network is gone for N seconds ----------------
  DateTime? _dropUntil;
  Timer? _dropTimer;
  bool get _dropping =>
      !kReleaseMode && _dropUntil != null && DateTime.now().isBefore(_dropUntil!);

  /// Replaces the stream's url/headers before it is opened (test tones).
  StreamOverride? streamOverride;

  // --- volume inputs -------------------------------------------------------
  double _userVolume = 1.0;
  AudioSettings? _audio;
  double? _currentLufs;
  double _sleepFade = 1.0;
  int? _sleepWindowMs;
  double _fadeIn = 1.0;
  /// Device-setting switches (fade, skip silence, pause rules); see player_prefs.dart.
  PlayerPrefs prefs = const PlayerPrefs();
  /// Ramp of the play/pause fade (separate from [fadeIn], which the alarm owns).
  Timer? _softTimer;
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

  /// Fires when a song that was playing sits buffering with no progress.
  Timer? _stallTimer;

  /// Buffering this long with no progress, mid-song, counts as a dead stream
  /// (it waits and retries with a fresh link, never skips).
  static const _stallAfter = Duration(seconds: 8);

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
        // Opening a song at 1:20 first reports 0:00: not a real position.
        if (_awaitingFirstSound && p < _watchFrom) return;
        _lastPosition = p;
        if (p > _watchFrom + const Duration(milliseconds: 500)) {
          _awaitingFirstSound = false;
          if (_openedForRetry && _snap.playing) {
            _openedForRetry = false;
            _recovery.recovered();
          }
        }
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
    _subs.add(s.buffering.listen((b) {
        _emit(_snap.copyWith(buffering: b));
        _watchStall(b);
      }));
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
    // The connection coming back means: retry at once, don't wait out the delay.
    try {
      _subs.add(
        Connectivity().onConnectivityChanged.listen((r) {
          if (r.any((c) => c != ConnectivityResult.none)) {
            _recovery.connectivityRestored();
          }
        }, onError: (Object _) {}),
      );
    } catch (e) {
      appLog('[player] connectivity watch not available: $e');
    }
    if (!kReleaseMode) {
      _subs.add(networkDropRequests.listen((s) => unawaited(_startNetworkDrop(s))));
    }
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
      _wantPlay = true;
      _reportTimer = Timer.periodic(
        const Duration(seconds: 5),
        (_) => _report(PlayerStatus.playing),
      );
    }
    // While waiting for the connection the stopped player is not the person's
    // pause, and its position is not the song's: tell the core nothing.
    if (_book.currentId != null && !_recovery.isWaiting) {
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
      _onStreamFailed('stream ended early');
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

  /// The loaded stream failed. First decide whose fault it is: the connection
  /// (wait, never skip) or the song (tell the core, which tries another
  /// source or moves on). See [PlaybackRecovery].
  void _onStreamFailed(String why, {String? message, Duration? position}) {
    if (_disposed || _book.currentId == null) return;
    unawaited(_recovery.onFailure(message ?? why, why: why, position: position));
  }

  /// The loaded stream can't be played (the song's fault): the core tries
  /// another source (or the next song) and answers with `StreamRefreshed` /
  /// `NowPlaying`.
  void _reportFailure(String why, {Duration? position}) {
    if (_failureReported || _book.currentId == null) return;
    _failureReported = true;
    _stuckTimer?.cancel();
    _timing('stream failed ($why), asking the core for another');
    appLog('[player] stream failed for good ($why), the core tries another source');
    _report(PlayerStatus.error, position: position ?? _lastPosition);
  }

  /// Is the network really usable? Connectivity must say online and the
  /// stream's host must accept a connection (a Wi-Fi with no internet says
  /// online). Used when an error message can't tell the cause.
  Future<bool> _probeOnline() async {
    if (_dropping) return false;
    try {
      final r = await Connectivity().checkConnectivity();
      if (r.every((c) => c == ConnectivityResult.none)) return false;
    } catch (_) {
      /* no connectivity info: rely on the probe */
    }
    try {
      final uri = Uri.parse(_currentStream?.url ?? '');
      if (uri.host.isEmpty) return true;
      final port = uri.hasPort ? uri.port : (uri.scheme == 'http' ? 80 : 443);
      final socket = await Socket.connect(
        uri.host,
        port,
        timeout: const Duration(seconds: 4),
      );
      socket.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// One retry while waiting: tell the core where the song is, then have it
  /// resolve the song again and send it back (`NowPlaying` at that position).
  Future<void> _retryPlayback(Duration position, bool play) async {
    await core.reportPlayerState(
      status: play ? PlayerStatus.playing : PlayerStatus.paused,
      positionMs: position.inMilliseconds,
      durationMs: _lastDuration?.inMilliseconds,
    );
    _expectRetry = true;
    await core.resumePlayback(autoplay: play);
  }

  void _onWaitingChanged() {
    if (_recovery.isWaiting) {
      // Stop the half-dead stream (and any preloaded song it jumped to).
      _stuckTimer?.cancel();
      _reportTimer?.cancel();
      _openedForRetry = false;
      unawaited(_player.pause());
    } else {
      _openedForRetry = false;
    }
  }

  /// Buffering started or ended: if it lasts [_stallAfter] with the position
  /// stuck, treat it like a dropped connection.
  void _watchStall(bool buffering) {
    _stallTimer?.cancel();
    if (!buffering || _disposed || _recovery.isWaiting || !_wantPlay) return;
    // Opening a song is watched by [_watchForStuck] (20 s), not here.
    if (_openedAt != null || _awaitingFirstSound || _book.currentId == null) return;
    if (isLocalUrl(_currentStream?.url)) return;
    final id = _book.currentId;
    final from = _lastPosition;
    _stallTimer = Timer(_stallAfter, () {
      if (_disposed || _book.currentId != id || _recovery.isWaiting) return;
      if (!_snap.buffering || !_wantPlay) return;
      if (_lastPosition > from + const Duration(milliseconds: 300)) return;
      _onStreamFailed(
        'stalled ${_stallAfter.inSeconds} s while buffering',
        message: 'stream stalled: timed out',
      );
    });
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
        _onStreamFailed('no sound after ${_stuckAfter.inSeconds} s');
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
      _timing('stream broke at $oldPosition, reloading the song');
      // A dropped connection ends a stream early too: that waits (same song,
      // same position); a broken song goes to the core.
      _onStreamFailed(
        'stream broke part-way',
        message: 'stream ended early',
        position: oldPosition,
      );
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
    _onStreamFailed('player error: $message', message: message);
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
        _wantPlay = false;
        await _player.pause();
      case PlaybackUpdateKind.queueEnded:
        _recovery.cancel('the queue ended');
        await _stopInternal();
      case PlaybackUpdateKind.queueChanged:
        _emit(_snap.copyWith(queue: () => u.queue));
      case PlaybackUpdateKind.error:
        final m = u.message;
        // "Waiting for connection" is a state, not an error to show.
        if (m != waitingForNetworkMessage) {
          _emit(_snap.copyWith(lastError: () => m));
        }
        if (m != null) {
          // The core may have found the connection down while looking for
          // another stream: it keeps the song and we wait. A skipped song
          // gets its one message ("Couldn't play <title>, skipped").
          _recovery.onCoreMessage(
            m,
            position:
                _recovering?.position ??
                (_endedReported ? Duration.zero : _lastPosition),
          );
        }
      case PlaybackUpdateKind.trackUpdated:
        // Better details for the song now playing (a cover found later):
        // refresh what is shown, no playback change.
        final t = u.track;
        if (t != null && t.id == _snap.track?.id) {
          _emit(_snap.copyWith(track: () => t));
        }
    }
  }

  /// An address nothing answers on (debug network-drop hook only).
  static const _unreachableUrl = 'http://10.255.255.1/serene-network-drop.mp3';

  Future<mk.Media> _mediaFor(ResolvedStream s, {Duration? start}) async {
    var url = s.url;
    var headers = s.headers;
    final o = await streamOverride?.call(s);
    if (o != null) {
      url = o.url;
      headers = o.headers;
    }
    // Debug hook: while the "network drop" lasts, streams (never local
    // files) are fetched from an unreachable address, so the real error
    // path runs.
    if (_dropping && !isLocalUrl(url)) {
      url = _unreachableUrl;
      headers = const {};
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

    // While waiting for the connection, the song our own retry brought back
    // carries on; any other song means the person chose something else.
    var isRetry = false;
    if (_recovery.isWaiting) {
      isRetry =
          _expectRetry &&
          (pos == null ||
              (pos - _recovery.savedPosition).abs() <= const Duration(seconds: 3));
      if (!isRetry) _recovery.cancel('another song was started');
    }
    _expectRetry = false;

    final media = await _mediaFor(stream, start: pos);
    _book.reset(track.id);
    _currentStream = stream;
    _wantPlay = u.autoplay;
    _expectFrom(pos ?? Duration.zero);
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
    if (isRetry && u.autoplay) _openedForRetry = true;
    await _player.open(mk.Playlist([media]), play: u.autoplay);
    if (u.autoplay) {
      _watchForStuck(from: pos ?? Duration.zero);
    } else {
      _stuckTimer?.cancel();
      // A paused song is back once it is loaded again.
      if (isRetry) _recovery.recovered();
      _report(PlayerStatus.paused);
    }
  }

  /// A retry asked the core to send the song again; its `NowPlaying` is ours.
  bool _expectRetry = false;

  /// The song is being opened at [from]: the reset to 0:00 that opening causes
  /// is not a real position.
  void _expectFrom(Duration from) {
    _watchFrom = from;
    _awaitingFirstSound = from > Duration.zero;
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
    _currentStream = stream;
    _expectFrom(pos);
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
    _wantPlay = true;
    if (_recovery.isWaiting) {
      // Waiting for the connection: "play" means try again now.
      _recovery.connectivityRestored();
      return;
    }
    final soft = prefs.fadeMs;
    if (soft > 0) {
      _fadeIn = 0.0;
      _applyVolume();
    }
    await _player.play();
    if (soft > 0) unawaited(_softRamp(from: 0.0, to: 1.0, ms: soft));
    // A link loaded paused may have expired meanwhile: watch for silence.
    _watchForStuck(from: _lastPosition);
  }

  Future<void> pause() async {
    _wantPlay = false;
    _stuckTimer?.cancel();
    _openedAt = null;
    final soft = prefs.fadeMs;
    if (soft > 0 && _snap.playing) {
      // Fade out first, then pause, then reset for the next play.
      await _softRamp(from: _fadeIn, to: 0.0, ms: soft);
      await _player.pause();
      _fadeIn = 1.0;
      _applyVolume();
      return;
    }
    await _player.pause();
  }

  /// Linear ramp of the play/pause fade factor.
  Future<void> _softRamp({required double from, required double to, required int ms}) {
    _softTimer?.cancel();
    final done = Completer<void>();
    final started = DateTime.now();
    _softTimer = Timer.periodic(const Duration(milliseconds: 20), (t) {
      final f = (DateTime.now().difference(started).inMilliseconds / ms).clamp(0.0, 1.0).toDouble();
      _fadeIn = from + (to - from) * f;
      _applyVolume();
      if (f >= 1.0) {
        t.cancel();
        if (!done.isCompleted) done.complete();
      }
    });
    return done.future;
  }

  /// Reads the device-setting switches again (call after Settings changes one).
  Future<void> reloadPrefs() async {
    final before = prefs.skipSilence;
    prefs = await PlayerPrefs.load();
    if (prefs.skipSilence != before && _audio != null) {
      await applyAudioSettings(_audio!);
    }
    _applyVolume();
  }

  Future<void> playPause() => _snap.playing ? pause() : play();

  Future<void> seek(Duration position) async {
    _awaitingFirstSound = false;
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
    _wantPlay = false;
    _recovery.cancel('stopped');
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
        buildAudioFilter(
          mono: s.mono,
          balance: s.balance,
          skipSilence: prefs.skipSilence,
        ),
      );
    }
    _applyVolume();
  }

  /// The user's own volume, 0..1.
  Future<void> setUserVolume(double v) async {
    _userVolume = v.clamp(0.0, 1.0).toDouble();
    _applyVolume();
    // "Pause when the volume is 0" (the app's own volume).
    if (prefs.pauseOnVolumeZero && _userVolume == 0.0 && _snap.playing) {
      unawaited(pause());
    }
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

  // ===========================================================================
  // Debug hook: pretend the network is gone
  // ===========================================================================

  /// `adb shell am broadcast -a music.serene.debug.NETWORK_DROP --ei seconds 20
  /// -p music.serene.app.debug` (debug builds only). For [seconds] the song
  /// is fetched from an unreachable address, so a real stream error happens;
  /// then the connection "comes back" and recovery runs.
  Future<void> _startNetworkDrop(int seconds) async {
    if (kReleaseMode || _disposed) return;
    _dropTimer?.cancel();
    _dropUntil = DateTime.now().add(Duration(seconds: seconds));
    appLog('[player] network drop hook started: $seconds s (streams go to an unreachable address)');
    _dropTimer = Timer(Duration(seconds: seconds), _endNetworkDrop);
    final platform = _player.platform;
    if (platform is mk.NativePlayer) {
      // Fail in 5 s, not mpv's default 60 s.
      await platform.setProperty('network-timeout', '5');
    }
    final stream = _currentStream;
    final id = _book.currentId;
    if (stream == null || id == null || isLocalUrl(stream.url)) return;
    final pos = _lastPosition;
    final play = _snap.playing || _wantPlay;
    _expectFrom(pos);
    _book.reset(id);
    _preloaded = null;
    _failureReported = false;
    _endedReported = false;
    _lastPosition = pos;
    await _player.open(
      mk.Playlist([await _mediaFor(stream, start: pos)]),
      play: play,
    );
    if (play) _watchForStuck(from: pos);
  }

  void _endNetworkDrop() {
    if (_disposed) return;
    _dropUntil = null;
    appLog('[player] network drop hook ended: the connection is back');
    final platform = _player.platform;
    if (platform is mk.NativePlayer) {
      unawaited(platform.setProperty('network-timeout', '60'));
    }
    _recovery.connectivityRestored();
  }

  Future<void> dispose() async {
    _disposed = true;
    _dropTimer?.cancel();
    _stallTimer?.cancel();
    _recovery.dispose();
    _reportTimer?.cancel();
    _softTimer?.cancel();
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
