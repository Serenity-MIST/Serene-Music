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
import '../desktop/desktop.dart';
import '../desktop/desktop_voice.dart';
import '../device/device_links.dart' show appLog, networkDropRequests, publishAppMessage;
import '../device/native_bridge.dart';
import 'audio_filter_guard.dart';
import 'dj_mix.dart';
import 'dj_voice.dart';
import 'eq_controller.dart' show EqOutput, isAudioOutputError;
import 'log_safe.dart';
import 'moments_calls.dart';
import 'mpv_guard.dart';
import 'mpv_options.dart';
import 'network_wait.dart';
import 'open_target.dart';
import 'player_errors.dart';
import 'player_math.dart';
import 'play_timing.dart';
import 'player_prefs.dart';
import 'player_types.dart';
import 'skip_preview.dart';
import 'stale_event_gate.dart';
import '../../diagnostics/app_log.dart' show AppLog;
import 'track_preparer.dart' show TapClock;
import 'volume_log.dart';

/// Shows the uploads that may be a song no source had a sure match for. The app
/// shell sets it.
void Function(Track track)? openSongChoices;

class SerenePlayer implements EqOutput, MixHost {
  SerenePlayer._(this._player) {
    _recovery = PlaybackRecovery(
      hasTrack: () => _book.currentId != null,
      isLocal: _playingFromFile,
      position: () => _wantedPlace ?? _lastPosition,
      wantsToPlay: () => _wantPlay,
      isOnline: _probeOnline,
      reportFailure: (why, position) => _reportFailure(why, position: position),
      retry: _retryPlayback,
      showMessage: publishAppMessage,
      log: (line) => appLog('[player] ${logSafe(line)}'),
    );
    _recovery.waiting.addListener(_onWaitingChanged);
  }

  /// Creates the player and subscribes to the core's playback events.
  /// `MediaKit.ensureInitialized()` must already have been called (bootstrap).
  static Future<SerenePlayer> create({mk.Player? player}) async {
    // Warnings too: a stream that drops or a file that is damaged shows there first.
    final own = player ?? mk.Player(configuration: const mk.PlayerConfiguration(logLevel: mk.MPVLogLevel.warn));
    await MpvGuard.watch(own);
    final p = SerenePlayer._(own);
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
  /// Always the ORIGINAL stream: probes look at the source host, never at the
  /// relay's 127.0.0.1 address.
  ResolvedStream? _currentStream;

  /// The address actually opened for the song now loaded / the preloaded one
  /// (the relay URL, or a file:// URL for a saved song).
  String? _openedUrl;
  String? _preloadedOpenedUrl;

  /// Asks the core for the relay URL (injectable for tests).
  Future<String> Function(ResolvedStream stream) relay = (s) => core.relayUrl(stream: s);

  /// The song plays from a file on the phone: the stream's own url says so, or
  /// the relay handed back a saved file.
  bool _playingFromFile() =>
      isLocalUrl(_currentStream?.url) || (_openedUrl?.startsWith('file:') ?? false);

  /// What the person wants: playing (true) or paused. Errors don't change it.
  bool _wantPlay = false;

  /// A retry opened the song again and sound hasn't started yet.
  bool _openedForRetry = false;

  /// The song was just opened at [_watchFrom]: the position resets that open
  /// causes (back to 0) are not real.
  bool _awaitingFirstSound = false;

  /// The saved place this stream could not move to. Kept until there is
  /// sound, so another link still starts there.
  Duration? _wantedPlace;

  /// Opens a link again from its beginning, at most once per load.
  final FilterReopenGuard _startReopen = FilterReopenGuard();
  Timer? _startReopenTimer;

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

  /// The `af` value mpv has (mono): set only on change.
  final AfTracker _af = AfTracker();

  /// Filters this phone's mpv refused (never set again) and the one-reopen guard.
  final UnsupportedFilters _unsupported = UnsupportedFilters();
  final FilterReopenGuard _filterReopen = FilterReopenGuard();
  String? _channels;

  static double? _lufsOf(Track t, ResolvedStream s) => s.loudnessLufs ?? t.loudnessLufs;
  double _sleepFade = 1.0;
  int? _sleepWindowMs;
  double _fadeIn = 1.0;
  /// Device-setting switches (fade, skip silence, pause rules); see player_prefs.dart.
  PlayerPrefs prefs = const PlayerPrefs();
  final StreamController<PlayerPrefs> _prefsChanges = StreamController<PlayerPrefs>.broadcast();

  /// Fires with the new prefs whenever [reloadPrefs] finds a change (Settings
  /// calls [reloadPrefs] after every playback / notification setting).
  Stream<PlayerPrefs> get prefsChanges => _prefsChanges.stream;
  /// Ramp of the play/pause fade (separate from [fadeIn], which the alarm owns).
  Timer? _softTimer;
  bool _ducked = false;

  /// About -16 dB (mpv's scale is cubic), close to what Android does itself.
  static const _duckedTo = 0.55;
  Timer? _fadeInTimer;

  // --- extras: all of these do nothing while their setting is off ----------
  /// The core's good starts, scores and DJ lines. Faked in tests.
  MomentsCalls moments = const MomentsCalls();

  /// The blend's part of the volume, and the music lowered under the DJ's
  /// voice. Both are exactly 1.0 when nothing of the kind is going on.
  double _mixFade = 1.0;
  double _voiceDuck = 1.0;

  /// Made the first time the setting is on.
  DjMixer? _dj;
  DjVoice? _djVoice;

  /// The entry preloaded in the playlist, for the blend's own player.
  mk.Media? _preloadedMedia;

  /// Tempo of the song playing and the next one, asked for when it preloads.
  final Map<String, double?> _bpm = {};

  /// The song opened at its good part (so its start is not "corrected").
  String? _goodStartFor;

  /// The audio session the equaliser is on; null = the normal way out.
  int? _eqSession;

  /// A stop was counted and the music has not come back yet.
  bool _stopNoted = false;

  // --- next / previous show at once ---------------------------------------
  final TrackCache _trackCache = TrackCache();

  /// Next and previous: the new song is shown at once while the core works.
  late final SkipPreview _skip = SkipPreview(
    read: () => _snap,
    write: _emit,
    lookup: (id) => core.getTrack(trackId: id),
    cache: _trackCache,
    preloadedTrack: () => _preloaded?.track,
    silence: (on) {
      if (on) {
        _gate.bump(); // a skip started: the old song's events are stale
        _dj?.abort('skipped', keepPlace: false);
        _djVoice?.stop();
      }
      _silenced = on;
      _applyVolume();
    },
    seekToStart: () => seek(Duration.zero),
    stopOld: _stopOldQuietly,
  );

  /// The next pause event is ours (the old song stopped for good): not the
  /// person's pause, so the core is told nothing.
  bool _quietPause = false;

  Future<void> _stopOldQuietly() async {
    _quietPause = _snap.playing;
    await _player.pause();
  }

  /// The old song is muted while a skip is waiting for the core.
  bool _silenced = false;

  /// Drops an error or end that belongs to the song we just left.
  final StaleEventGate _gate = StaleEventGate();

  /// When a finger touched each song row (set by the preparer's provider).
  /// Used to log tap to sound; null = not measured.
  TapClock? tapClock;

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

  /// Where the time between the core's event and the first sound goes.
  final PlayTimeline _timeline = PlayTimeline();

  /// When each NowPlaying arrived, before it waited in the event chain.
  final Expando<DateTime> _receivedAt = Expando<DateTime>('receivedAt');

  /// The last NowPlaying that arrived: an older one still waiting its turn is
  /// not opened any more.
  PlaybackUpdate? _newestSong;

  /// Completes when a newer song than [_newestSong] arrives.
  Completer<void> _newerSong = Completer<void>();
  bool _outdated(PlaybackUpdate u) {
    if (identical(u, _newestSong)) return false;
    appLog('[player] a newer song came, this one is not opened');
    return true;
  }

  /// The person (not a call or another app) paused or stopped the music.
  void Function()? onPersonStopped;

  /// Songs whose stream already gave way at its very start (see [_onIndexChanged]).
  String? _brokeAtStart;

  /// Playing, or it will as soon as the connection is back.
  bool get wantsSound => _snap.playing || (_recovery.isWaiting && _wantPlay);

  /// Which probing options mpv has (local file or stream).
  final OpenOptionSwitcher _openOptions = OpenOptionSwitcher();

  /// When the current load was opened (start-time measurements).
  DateTime? _openedAt;
  Duration _watchFrom = Duration.zero;

  /// No sound this long after opening (while meant to play) = failed stream.
  static const _stuckAfter = Duration(seconds: 20);

  /// A stream that could not move to the saved place has this long to be heard
  /// from its beginning before the same link is opened again.
  static const _startReopenAfter = Duration(seconds: 5);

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
      // Never load side files (a .lrc beside a saved song, covers, subtitles):
      // a failed side file is not a failed song.
      await platform.setProperty('sub-auto', 'no');
      await platform.setProperty('audio-file-auto', 'no');
      await platform.setProperty('cover-art-auto', 'no');
      // Audio only: no video track for a cover picture inside a saved song
      // (media_kit already sets both; this keeps them if its defaults change).
      await platform.setProperty('vid', 'no');
      await platform.setProperty('audio-display', 'no');
      // Memory: mpv keeps up to 150 MB ahead and 50 MB behind by default. A
      // song is 3 to 10 MB, so 16 MB ahead and 4 MB behind hold a whole song
      // (and the start of the next) for a fraction of the memory.
      await platform.setProperty('demuxer-max-bytes', '16MiB');
      await platform.setProperty('demuxer-max-back-bytes', '4MiB');
      // On a PC mpv can't make the file it wants to wait in, and says so in the
      // log for each song. The whole song fits in memory, so it isn't needed.
      if (isDesktop) await platform.setProperty('cache-on-disk', 'no');
    }
    final s = _player.stream;
    _subs.add(
      s.position.listen((p) {
        // A skip is waiting for the core: the old song's position isn't real.
        if (_skip.pending) return;
        _gate.firstSignal();
        // Opening a song at 1:20 first reports 0:00: not a real position.
        if (_awaitingFirstSound && p < _watchFrom) return;
        _lastPosition = p;
        if (p > _watchFrom + const Duration(milliseconds: 500)) {
          _awaitingFirstSound = false;
          _wantedPlace = null;
          _startReopenTimer?.cancel();
          _stopNoted = false;
          if (_openedForRetry && _snap.playing) {
            _openedForRetry = false;
            _recovery.recovered();
          }
        }
        // The true first sound: the first position that moved (not 500 ms later).
        if (_openedAt != null && _timeline.onPosition(p, _watchFrom)) {
          final ms = DateTime.now().difference(_openedAt!).inMilliseconds;
          // Read with: adb logcat -s flutter (the core's part: -s serene).
          _timing('first sound $ms ms after open');
          unawaited(_logSound());
          final id = _book.currentId;
          final tap = id == null ? null : tapClock?.sound(id);
          if (tap != null) appLog(TapClock.line(tap));
          final line = _timeline.line(tapMs: tap?.ms, prepared: tap?.prepared);
          if (line != null) {
            _timing(line);
            final took = tap?.ms ?? _timeline.eventToSoundMs;
            if (took != null) unawaited(moments.noteSongStart(took));
          }
        }
        // Recovery counts sound from 500 ms on (a reset to 0 is not sound).
        if (_openedAt != null && p > _watchFrom + const Duration(milliseconds: 500)) {
          _openedAt = null;
          _stuckTimer?.cancel();
        }
        _emit(_snap.copyWith(position: p));
        if (prefs.djMixSeconds > 0 || _dj != null) _feedMixer(p);
      }),
    );
    _subs.add(
      s.duration.listen((d) {
        if (d > Duration.zero && !_skip.pending) {
          _lastDuration = d;
          _emit(_snap.copyWith(duration: () => d));
        }
      }),
    );
    _subs.add(s.playing.listen(_onPlaying));
    _subs.add(s.buffering.listen((b) {
        if (_skip.pending) return;
        _gate.firstSignal();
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
    _subs.add(s.log.listen(_engineSaid));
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
      appLog('[player] connectivity watch not available: ${logSafe('$e')}');
    }
    if (!kReleaseMode) {
      _subs.add(networkDropRequests.listen((s) => unawaited(_startNetworkDrop(s))));
    }
    _subs.add(
      core.playbackEvents().listen(
        (u) {
          if (u.kind == PlaybackUpdateKind.nowPlaying) {
            _receivedAt[u] = DateTime.now();
            _newestSong = u;
            _newerSong.complete();
            _newerSong = Completer<void>();
          }
          _eventChain = _eventChain
            .then((_) => _handle(u))
            .catchError(
              (Object e) => _emit(_snap.copyWith(lastError: () => '$e')),
            );
        },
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
    if (!playing) {
      // Paused by anything (a person, a call, a voice note, the sleep timer).
      _dj?.abort('paused');
      _djVoice?.stop();
    }
    if (!playing && _quietPause) {
      _quietPause = false;
      _reportTimer?.cancel();
      return;
    }
    _reportTimer?.cancel();
    if (playing) {
      _wantPlay = true;
      _reportTimer = Timer.periodic(
        const Duration(seconds: 5),
        (t) {
          _report(PlayerStatus.playing);
          if (t.tick % 12 == 0) unawaited(_logPlaying());
        },
      );
    }
    // While waiting for the connection the stopped player is not the person's
    // pause, and its position is not the song's: tell the core nothing.
    if (_book.currentId != null && !_recovery.isWaiting && !_skip.pending) {
      _report(playing ? PlayerStatus.playing : PlayerStatus.paused);
    }
  }

  void _onCompleted() {
    // With a preloaded entry media_kit moves on by itself (handled by the
    // index change); `completed` means the last entry finished.
    if (_book.currentId == null || _endedReported) return;
    // The song failed and the core looks for another stream.
    if (_failureReported) return;
    // The person pressed next: the core is already moving on.
    if (_skip.pending) return;
    if (!_gate.accept()) {
      appLog('[player] dropped stale error/completed from an older song');
      return;
    }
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
    if (_disposed || _book.currentId == null || _failureReported) return;
    unawaited(_classifyAndRecover(why, message: message, position: position));
  }

  /// mpv only says "Failed to open" for a link YouTube refuses (403) as well
  /// as for no signal. Ask the link itself first: a refused link is reported
  /// at once (the core tries another source) instead of waiting for a signal
  /// that is already there (this waited 3 minutes in the 21 Dec log).
  Future<void> _classifyAndRecover(String why, {String? message, Duration? position}) async {
    final m = (message ?? why).toLowerCase();
    final s = _currentStream;
    // Asking takes seconds. The person may choose another song meanwhile, which
    // must not be skipped or paused for this one.
    final failed = (_book.currentId, _openedUrl, _gate.generation);
    bool still() => !_disposed && !_skip.pending && failed == (_book.currentId, _openedUrl, _gate.generation);
    if (m.contains('failed to open') && s != null && !_recovery.isWaiting) {
      final status = await linkStatus(s.url, s.headers);
      if (!still()) return;
      if (isRefusedLinkStatus(status)) {
        appLog('[player] the source refused this link (HTTP $status), trying another source');
        _reportFailure('link refused (HTTP $status)', position: position);
        return;
      }
    }
    await _recovery.onFailure(message ?? why, why: why, position: position, still: still);
  }

  /// The HTTP status a link answers with for its first bytes, or null when
  /// it can't be reached (no signal) or isn't http(s). Overridable in tests.
  @visibleForTesting
  Future<int?> Function(String url, Map<String, String> headers) linkStatus = probeLinkStatus;

  /// The loaded stream can't be played (the song's fault): the core tries
  /// another source (or the next song) and answers with `StreamRefreshed` /
  /// `NowPlaying`.
  void _reportFailure(String why, {Duration? position}) {
    if (_failureReported || _book.currentId == null) return;
    _failureReported = true;
    _stuckTimer?.cancel();
    _startReopenTimer?.cancel();
    _timing('stream failed (${logSafe(why)}), asking the core for another');
    appLog('[player] stream failed for good (${logSafe(why)}), the core tries another source');
    _report(PlayerStatus.error, position: position ?? _wantedPlace ?? _lastPosition);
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
      final target = probeTarget(_currentStream?.url);
      if (target == null) return true;
      final socket = await Socket.connect(
        target.host,
        target.port,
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
      _noteStop('waiting for the network');
      // Stop the half-dead stream (and any preloaded song it jumped to).
      _stuckTimer?.cancel();
      _startReopenTimer?.cancel();
      _reportTimer?.cancel();
      _openedForRetry = false;
      unawaited(_player.pause());
    } else {
      _openedForRetry = false;
    }
  }

  String? _engineLast;
  var _engineTimes = 0;

  /// What the sound engine itself complains about; the same line over and over is counted.
  void _engineSaid(mk.PlayerLog l) {
    final line = '${l.prefix}: ${logSafe(l.text)}';
    if (line == _engineLast) {
      _engineTimes++;
      if (_engineTimes % 50 != 0) return;
      appLog('[player] engine says, now $_engineTimes times: $line');
      return;
    }
    _engineLast = line;
    _engineTimes = 1;
    appLog('[player] engine says (${l.level}) $line');
  }

  Stopwatch? _waiting;

  /// A song that has to wait for more of itself, and for how long.
  void _noteWait(bool buffering) {
    if (buffering) {
      if (_wantPlay && _openedAt == null) _waiting ??= Stopwatch()..start();
      return;
    }
    final ms = _waiting?.elapsedMilliseconds;
    _waiting = null;
    if (ms != null && ms >= 200) appLog('[player] the sound waited $ms ms for more of the song at ${_lastPosition.inSeconds} s');
  }

  /// Each minute of music: where it is, how much is ready ahead and how fast it comes in.
  Future<void> _logPlaying() async {
    final platform = _player.platform;
    if (platform is! mk.NativePlayer) return;
    const ask = {'demuxer-cache-duration': 's ready ahead', 'cache-speed': 'bytes/s coming in', 'audio-bitrate': 'bits/s', 'volume': 'engine volume'};
    final said = ['at ${_lastPosition.inSeconds} of ${_lastDuration?.inSeconds ?? '?'} s'];
    for (final e in ask.entries) {
      try {
        final v = await platform.getProperty(e.key);
        final n = double.tryParse(v);
        if (n != null) said.add('${n.round()} ${e.value}');
      } catch (_) {}
    }
    appLog('[player] playing: ${said.join(', ')}');
  }

  /// Buffering started or ended: if it lasts [_stallAfter] with the position
  /// stuck, treat it like a dropped connection.
  void _watchStall(bool buffering) {
    _stallTimer?.cancel();
    _noteWait(buffering);
    if (!buffering || _disposed || _recovery.isWaiting || !_wantPlay) return;
    // Opening a song is watched by [_watchForStuck] (20 s), not here.
    if (_openedAt != null || _awaitingFirstSound || _book.currentId == null) return;
    if (_playingFromFile()) return;
    final id = _book.currentId;
    final from = _lastPosition;
    _stallTimer = Timer(_stallAfter, () {
      if (_disposed || _book.currentId != id || _recovery.isWaiting) return;
      if (!_snap.buffering || !_wantPlay) return;
      if (_lastPosition > from + const Duration(milliseconds: 300)) return;
      _noteStop('stalled');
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
    _timeline.arm();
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
    if (_skip.pending) {
      // A skip is waiting for the core, which ends the old song itself: keep
      // the book in step, but this is not an advance and nothing is reported.
      _book.onIndexChanged(index);
      _book.dropPendingEcho();
      return;
    }
    final oldId = _book.currentId;
    final early = _endedEarly();
    final oldPosition = _lastPosition;
    final adv = _book.onIndexChanged(index);
    if (adv == null) return;
    if (_failureReported && oldId != null) {
      // Not the end of the song: it failed, and mpv went on to the next one
      // while the core looks for another stream. Silence until it is here.
      _book.dropPendingEcho();
      _recovering = (id: oldId, position: _wantedPlace ?? oldPosition);
      _quietPause = _snap.playing;
      unawaited(_player.pause());
      return;
    }
    if (early && oldId != null) {
      _book.dropPendingEcho();
      _dj?.abort('the stream broke', keepPlace: false);
      _djVoice?.stop();
      // The stream broke part-way (often while paused) and media_kit jumped
      // to the preloaded song. That is not the end of the song: get a new
      // stream for it and reload it where it stopped.
      _recovering = (id: oldId, position: oldPosition);
      _timing('stream broke at $oldPosition, reloading the song');
      // A dropped connection ends a stream early too: that waits (same song,
      // same position); a broken song goes to the core.
      // Nothing heard yet: the link would not open. The same source gets one
      // more go with a new link before all sources are searched again.
      final atStart = _awaitingFirstSound || oldPosition < const Duration(milliseconds: 500);
      final again = atStart && _brokeAtStart != oldId;
      if (atStart) _brokeAtStart = oldId;
      _onStreamFailed(
        'stream broke part-way',
        message: again ? 'failed to open' : 'stream ended early',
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
    _brokeAtStart = null;
    _currentStream = next?.stream ?? _currentStream;
    _openedUrl = _preloadedOpenedUrl;
    _preloadedOpenedUrl = null;
    _preloadedMedia = null;
    _currentLufs = next == null ? null : _lufsOf(next.track, next.stream);
    _logNormalise(_currentLufs);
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
    _dj?.onAdvanced();
    unawaited(_djVoice?.onAdvanced(adv.newTrackId) ?? Future<void>.value());
    _applyVolume();
    unawaited(_logSound());
  }

  /// mpv could not start the audio filter chain. Drop all filters, remember
  /// which ones failed, and reopen the SAME song at the same place (once per
  /// song). Never reported to the core, never a skip.
  Future<void> _onAudioFilterRefused() async {
    final af = _af.applied ?? '';
    _unsupported.mark(af);
    appLog('[player] audio filter refused, playing without it: $af');
    final platform = _player.platform;
    if (platform is mk.NativePlayer) {
      try {
        await platform.setProperty('af', '');
        _af.force('');
      } catch (e) {
        appLog('[player] could not clear the audio filter: ${logSafe('$e')}');
      }
    }
    final id = _book.currentId;
    if (id == null) return;
    // In line with the core's events, so it never opens over a newer song.
    _eventChain = _eventChain.then((_) async {
      if (_disposed || _book.currentId != id || _currentStream == null || _skip.pending) return;
      if (!_filterReopen.shouldReopen(id)) {
        appLog('[player] audio filter refused again, not reopening');
        return;
      }
      await _reopenSameSong(id);
    }).catchError((Object e) => _emit(_snap.copyWith(lastError: () => '$e')));
  }

  /// Opens the song now loaded again at the same position, with the same
  /// play / pause state, without telling the core. [fromStart]: at its
  /// beginning, with no move asked of the player at all.
  Future<void> _reopenSameSong(String id, {bool fromStart = false}) async {
    final stream = _currentStream;
    if (stream == null) return;
    final pos = fromStart ? Duration.zero : _lastPosition;
    final play = _snap.playing || _wantPlay;
    final keep = _preloaded;
    _expectFrom(pos);
    _book.reset(id);
    _preloaded = null;
    _failureReported = false;
    _endedReported = false;
    _lastPosition = pos;
    final media = await _mediaFor(stream, start: fromStart ? null : pos);
    _openedUrl = media.uri;
    _preloadedOpenedUrl = null;
    final gen = _gate.bump();
    await _prepareOpen(media.uri);
    await _player.open(mk.Playlist([media]), play: play);
    _gate.opened(gen);
    if (play) _watchForStuck(from: pos);
    if (keep != null) await _preload(keep.track, keep.stream, force: false);
  }

  /// mpv could not move to a place in this stream. The link is not to blame
  /// (see [isCannotSeekError]): this song's good link was thrown away for it
  /// when the app opened, and music came 18 s later (24 Dec 2026 log).
  void _onCannotSeek(String message) {
    if (_skip.pending || !_gate.isOpened) {
      appLog('[player] dropped stale error/completed from an older song');
      return;
    }
    final id = _book.currentId;
    if (id == null) return;
    if (!_awaitingFirstSound) {
      appLog('[player] this stream can\'t be moved in (${logSafe(message)}), it plays on');
      return;
    }
    // Opened at a saved place: it plays from the beginning instead.
    final place = _wantedPlace = _watchFrom;
    appLog(
      '[player] this stream can\'t start at ${place.inSeconds} s (${logSafe(message)}), '
      'playing the same link from the beginning',
    );
    _awaitingFirstSound = false;
    _watchFrom = _lastPosition = Duration.zero;
    _emit(_snap.copyWith(position: Duration.zero));
    // Opened paused: nothing to hear yet, and "play" watches for silence.
    if (!_wantPlay) return;
    _watchForStuck();
    _startReopenTimer?.cancel();
    _startReopenTimer = Timer(_startReopenAfter, () {
      if (_disposed || _book.currentId != id || _wantedPlace == null) return;
      if (!_wantPlay || _skip.pending || _recovery.isWaiting || _failureReported) return;
      if (!_startReopen.shouldReopen(id)) return;
      appLog('[player] still silent, opening the same link once more from the beginning');
      _eventChain = _eventChain.then((_) async {
        // Something newer was loaded while this waited its turn.
        if (_disposed || _book.currentId != id || _wantedPlace == null || _failureReported) return;
        await _reopenSameSong(id, fromStart: true);
      }).catchError((Object e) => _emit(_snap.copyWith(lastError: () => '$e')));
    });
  }

  /// Another stream is being loaded: what the last one could not do is over.
  void _forgetWantedPlace() {
    _wantedPlace = null;
    _startReopenTimer?.cancel();
    _startReopen.reset();
  }

  void _onPlayerError(String message) {
    if (message.isEmpty) return;
    if (_eqSession != null && isAudioOutputError(message)) {
      // The equaliser's way out failed: back to the normal one, same song.
      unawaited(_leaveEqOutput());
      return;
    }
    if (isDesktop && isAudioOutputError(message)) {
      // No speakers or headphones: every song would fail the same way, so none is skipped.
      if (_snap.playing) {
        appLog('[player] no sound device: ${logSafe(message)}');
        publishAppMessage('No speakers or headphones found. Connect some, then press play.');
        unawaited(pause());
      }
      return;
    }
    if (isAudioFilterError(message)) {
      // Never the song's fault: drop the filter, play on. No failure, no skip.
      unawaited(_onAudioFilterRefused());
      return;
    }
    if (isIgnorablePlayerError(message)) {
      appLog('[player] ignored external file error: ${logSafe(message)}');
      return;
    }
    if (isCannotSeekError(message)) {
      _onCannotSeek(message);
      return;
    }
    if (_preloaded != null &&
        errorIsForPreloaded(message, current: _openedUrl, preloaded: _preloadedOpenedUrl)) {
      // The next song failed to load, not this one: drop it and play on.
      // When this song ends the core picks the next one afresh.
      appLog('[player] next song failed to load (${logSafe(message)}), the song playing carries on');
      unawaited(_dropPreloaded());
      return;
    }
    if (_skip.pending || !_gate.accept()) {
      appLog('[player] dropped stale error/completed from an older song');
      return;
    }
    _emit(_snap.copyWith(lastError: () => message));
    _onStreamFailed('player error: $message', message: message);
  }

  // ===========================================================================
  // Reporting to the core
  // ===========================================================================

  void _report(PlayerStatus status, {Duration? position}) {
    // The old song's state is not the core's concern while a skip is pending.
    if (_skip.pending) return;
    _reportFor(status, position: position, duration: _snap.duration);
  }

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
        onPersonStopped?.call();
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
      case PlaybackUpdateKind.choices:
        final unsure = u.track;
        final choose = openSongChoices;
        if (unsure != null && choose != null) {
          publishAppMessage(
            'Found uploads that may be ${unsure.title}',
            action: (label: 'Choose', run: () => choose(unsure)),
          );
        }
      case PlaybackUpdateKind.trackChanging:
        // The core moved to another song and is finding its stream: show it now.
        final changing = u.track;
        if (changing != null) _skip.onCoreChanging(changing);
      case PlaybackUpdateKind.trackUpdated:
        // Better details for the song now playing (a cover found later):
        // refresh what is shown, no playback change.
        final t = u.track;
        if (t != null) _trackCache.put(t);
        if (t != null && t.id == _snap.track?.id) {
          _emit(_snap.copyWith(track: () => t));
        }
    }
  }

  Future<mk.Media> _mediaFor(ResolvedStream s, {Duration? start}) async {
    // Order: the test-tone override, then the debug network-drop hook (an
    // unreachable address, no relay), then the core's relay, which saves the
    // song while it plays (direct link if it fails or takes over 24 s).
    final o = await streamOverride?.call(s);
    final t = await chooseOpenTarget(
      url: o?.url ?? s.url,
      headers: o?.headers ?? s.headers,
      overridden: o != null,
      dropping: _dropping,
      relay: () => relay(s),
      log: appLog,
    );
    return mk.Media(
      t.url,
      httpHeaders: t.headers.isEmpty ? null : t.headers,
      start: start,
    );
  }

  /// A song's file must never be a side file (.lrc, .txt, .part, ...): do not
  /// open it, and report it like a broken stream so the core falls back to
  /// another source. (Straight to the failure report: a wrong file is the
  /// song's fault, never the connection's.)
  void _refuseSidecar(String uri) {
    appLog('[player] refused to open a side file as audio: ${logSafe(uri)}');
    _skip.settle();
    _reportFailure('refused to open a side file as audio');
  }

  /// Sets the probing options for the kind of file about to be opened (a
  /// saved file or a stream), only when they differ from what mpv has.
  Future<void> _prepareOpen(String url) async {
    final change = _openOptions.change(url);
    if (change == null) return;
    final platform = _player.platform;
    if (platform is! mk.NativePlayer) return;
    try {
      for (final e in change.entries) {
        await platform.setProperty(e.key, e.value);
      }
    } catch (e) {
      appLog('[player] open options not set: ${logSafe('$e')}');
    }
  }

  Future<void> _onNowPlaying(PlaybackUpdate u) async {
    _preloadToken++; // a preload still finding its address is for the old song
    final track = u.track;
    final stream = u.stream;
    if (track == null || stream == null) return;
    _timeline.begin(received: _receivedAt[u]);
    _trackCache.put(track);
    // The core answered a skip: it is no longer undone by the safety timer.
    _skip.confirm();
    // A pause pressed while the skip waited wins over the core's autoplay.
    final autoplay = _skip.autoplayFor(u.autoplay);
    var pos = u.positionMs == null
        ? null
        : Duration(milliseconds: u.positionMs!);

    // Echo of a gapless advance: already playing, don't reload.
    if (_book.consumeAdvanceEcho(track.id)) {
      final atGoodPart = _goodStartFor == track.id || (_dj?.active ?? false);
      _skip.settle();
      _currentStream = stream;
      // The volume chosen when the song began stays: no jump while it plays.
      _currentLufs ??= _lufsOf(track, stream);
      _emit(
        _snap.copyWith(
          track: () => track,
          duration: () => _snap.duration ?? _msToDuration(track.durationMs),
          lastError: () => null,
        ),
      );
      if (pos != null &&
          !atGoodPart &&
          (pos - _snap.position).abs() > const Duration(seconds: 3)) {
        await _player.seek(pos);
      }
      _applyVolume();
      return;
    }

    if (_outdated(u)) return;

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
    _dj?.abort('another song', keepPlace: false);
    _djVoice?.stop();
    _goodStartFor = null;

    // A song from 0:00 may start at its good part. Asked while its address is
    // found, so it costs no time (0.15 s at the very most).
    _GoodStart? good;
    if (prefs.goodPartStart && autoplay && !isRetry && (pos ?? Duration.zero) == Duration.zero) {
      good = _GoodStart(moments.goodPartStart(track.id));
    }
    // A newer song doesn't wait for this one's address (up to 24 s when its
    // source is slow or refuses: 7 s in the 26 Dec log).
    final found = await Future.any<mk.Media?>([
      _mediaFor(stream, start: pos),
      _newerSong.future.then((_) => null),
    ]);
    if (found == null) {
      _outdated(u);
      return;
    }
    var media = found;
    if (good != null) {
      final at = _sensibleStart(await good.soon(), track);
      if (at != null) {
        pos = at;
        media = mk.Media(media.uri, httpHeaders: media.httpHeaders, start: at);
        _goodStartFor = track.id;
        appLog('[player] starting at the good part (${at.inSeconds} s)');
      }
    }
    if (_outdated(u)) return;
    if (_brokeAtStart != track.id) _brokeAtStart = null;
    if (autoplay && _softTimer != null) {
      // A pause was still fading the last song out.
      _endSoftRamp();
      _fadeIn = 1.0;
    }
    _book.reset(track.id);
    _filterReopen.reset();
    _forgetWantedPlace();
    _currentStream = stream;
    _openedUrl = media.uri;
    _preloadedOpenedUrl = null;
    _wantPlay = autoplay;
    _expectFrom(pos ?? Duration.zero);
    _preloaded = null;
    _endedReported = false;
    _failureReported = false;
    _recovering = null;
    _lastPosition = pos ?? Duration.zero;
    _lastDuration = _msToDuration(track.durationMs);
    _currentLufs = _lufsOf(track, stream);
    _logNormalise(_currentLufs);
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
    if (isRetry && autoplay) _openedForRetry = true;
    if (isNotPlayableSidecar(media.uri)) {
      _refuseSidecar(media.uri);
      return;
    }
    final gen = _gate.bump();
    await _prepareOpen(media.uri);
    _timeline.openStart();
    await _player.open(mk.Playlist([media]), play: autoplay);
    _timeline.openDone();
    _gate.opened(gen);
    // The new song is loaded: the old one's mute and the skip's guards end.
    _skip.settle();
    if (good != null && _goodStartFor == null) unawaited(_lateGoodStart(good, track));
    if (autoplay) {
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

  Future<void> _dropPreloaded() async {
    for (final i in _book.dropPreloaded()) {
      await _player.remove(i);
    }
    _preloaded = null;
    _preloadedOpenedUrl = null;
    _dj?.onNextChanged();
    _preloadedMedia = null;
    _emit(_snap.copyWith(preloadedTrackId: () => null));
  }

  Future<void> _onPreload(PlaybackUpdate u) async {
    final track = u.track;
    final stream = u.stream;
    if (track == null || stream == null) {
      // Nothing may follow by itself (taken out of the queue, "repeat this
      // song", "stop after this song").
      _preloadToken++;
      await _dropPreloaded();
      return;
    }
    await _preload(track, stream, force: false);
  }

  /// Bumped for every preload and every new song, so a slow preload that
  /// finishes late is dropped.
  int _preloadToken = 0;

  /// Get the next song ready without holding up anything else. Finding its
  /// address can take up to 24 s on weak signal (the relay's first answer), so
  /// that happens off the event chain; only the quick add to the playlist goes
  /// on it, and only if nothing changed meanwhile. (In the 23 Dec log a song
  /// the person tapped waited 15 s behind the next song's preload.)
  Future<void> _preload(
    Track track,
    ResolvedStream stream, {
    required bool force,
  }) async {
    if (_book.currentId == null) return; // nothing loaded yet
    if (isNotPlayableSidecar(stream.url)) {
      appLog('[player] refused to preload a side file as audio: ${logSafe(stream.url)}');
      return;
    }
    final token = ++_preloadToken;
    final current = _book.currentId;
    unawaited(() async {
      mk.Media media;
      Duration? goodStart;
      try {
        media = await _mediaFor(stream);
        if (prefs.goodPartStart && track.id != current) {
          goodStart = _sensibleStart(await _GoodStart(moments.goodPartStart(track.id)).within(const Duration(seconds: 1)), track);
          if (goodStart != null) media = mk.Media(media.uri, httpHeaders: media.httpHeaders, start: goodStart);
        }
      } catch (e) {
        appLog('[player] next song not ready: ${logSafe('$e')}');
        return;
      }
      _eventChain = _eventChain.then((_) async {
        if (_disposed || token != _preloadToken || _book.currentId != current) return;
        await _applyPreload(track, stream, media, force: force);
        if (goodStart != null) _goodStartFor = track.id;
        if (prefs.djMixSeconds > 0) unawaited(_askTempos(current, track.id));
        if (prefs.djVoice) _voice().onNext(current, track.id);
      }).catchError((Object e) => _emit(_snap.copyWith(lastError: () => '$e')));
    }());
  }

  Future<void> _applyPreload(
    Track track,
    ResolvedStream stream,
    mk.Media media, {
    required bool force,
  }) async {
    final plan = _book.planPreload(track.id, force: force);
    for (final i in plan.removeIndices) {
      await _player.remove(i);
    }
    _trackCache.put(track);
    if (plan.add) {
      _dj?.onNextChanged();
      await _prepareOpen(media.uri);
      await _player.add(media);
      _preloadedOpenedUrl = media.uri;
      _preloadedMedia = media;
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
    _dj?.abort('a new link', keepPlace: false);
    final media = await _mediaFor(stream, start: pos);
    _book.reset(stream.trackId);
    _forgetWantedPlace();
    // Another recording can be louder; the same one keeps its volume.
    final before = _currentStream;
    if (_currentLufs == null ||
        before?.pluginId != stream.pluginId ||
        before?.sourceRef != stream.sourceRef) {
      _currentLufs = stream.loudnessLufs ?? _currentLufs;
    }
    _currentStream = stream;
    _openedUrl = media.uri;
    _expectFrom(pos);
    _preloaded = null;
    _recovering = null;
    _failureReported = false;
    _endedReported = false;
    _lastPosition = pos;
    _emit(
      _snap.copyWith(
        position: pos,
        preloadedTrackId: () => null,
        lastError: () => null,
      ),
    );
    if (isNotPlayableSidecar(media.uri)) {
      _refuseSidecar(media.uri);
      return;
    }
    final gen = _gate.bump();
    await _prepareOpen(media.uri);
    await _player.open(mk.Playlist([media]), play: play);
    _gate.opened(gen);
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
    _skip.settle();
    _dj?.abort('stopped', keepPlace: false);
    _djVoice?.stop();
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
    _skip.notePlay();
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

  /// [instant]: no fade out (another app needs the microphone now).
  /// [byPerson]: false when a call or another app is the reason.
  Future<void> pause({bool instant = false, bool byPerson = true}) async {
    if (byPerson) onPersonStopped?.call();
    if (_snap.playing) appLog('[player] pause at ${_lastPosition.inSeconds} s (${byPerson ? 'asked for' : 'another app or a call'})');
    _skip.notePause();
    _wantPlay = false;
    _stuckTimer?.cancel();
    _openedAt = null;
    final soft = prefs.fadeMs;
    if (!instant && soft > 0 && _snap.playing) {
      // Fade out first, then pause, then reset for the next play.
      await _softRamp(from: _fadeIn, to: 0.0, ms: soft);
      // Play was pressed, or a song tapped, during the fade.
      if (_wantPlay) return;
      await _player.pause();
      _fadeIn = 1.0;
      _applyVolume();
      return;
    }
    await _player.pause();
  }

  /// Linear ramp of the play/pause fade factor.
  Future<void> _softRamp({required double from, required double to, required int ms}) {
    _endSoftRamp();
    final done = _softDone = Completer<void>();
    final started = DateTime.now();
    _softTimer = Timer.periodic(const Duration(milliseconds: 20), (t) {
      final f = (DateTime.now().difference(started).inMilliseconds / ms).clamp(0.0, 1.0).toDouble();
      _fadeIn = from + (to - from) * f;
      _applyVolume();
      if (f >= 1.0) _endSoftRamp();
    });
    return done.future;
  }

  Completer<void>? _softDone;
  void _endSoftRamp() {
    _softTimer?.cancel();
    _softTimer = null;
    _softDone?.complete();
    _softDone = null;
  }

  /// Reads the device-setting switches again (call after Settings changes one).
  Future<void> reloadPrefs() async {
    final old = prefs;
    prefs = await PlayerPrefs.load();
    if (prefs != old && !_disposed && !_prefsChanges.isClosed) {
      _prefsChanges.add(prefs); // the notification and lock screen follow at once
    }
    _applyVolume();
  }

  Future<void> playPause() => _snap.playing ? pause() : play();

  /// [chosen]: the person picked the place, which teaches where the good part is.
  Future<void> seek(Duration position, {bool chosen = true}) async {
    _awaitingFirstSound = false;
    _wantedPlace = null; // the person chose another place
    _dj?.abort('moved in the song', keepPlace: false);
    // Moving forward early in a song teaches where its good part is.
    final id = _book.currentId;
    if (chosen && id != null && _lastPosition < const Duration(seconds: 20) && position > _lastPosition + const Duration(seconds: 2)) {
      unawaited(moments.noteSeek(id, _lastPosition, position));
    }
    await _player.seek(position);
    _lastPosition = position;
    _emit(_snap.copyWith(position: position));
    _report(
      _snap.playing ? PlayerStatus.playing : PlayerStatus.paused,
      position: position,
    );
  }

  /// "Play the full song": back to 0:00 after a start at the good part.
  Future<void> playFullSong() => seek(Duration.zero);

  List<String> _queueIds(QueueState q) => [for (final i in q.items) i.trackId];

  Future<void> next() {
    final q = _snap.queue;
    final plan = q == null
        ? const SkipPlan.none()
        : planNext(
            ids: _queueIds(q),
            index: _skip.effectiveIndex(q.index),
            repeatAll: q.repeat == RepeatMode.all,
          );
    return _skip.run(plan, () async {
      await core.skipNext();
    });
  }

  final PreviousPresses _previousPresses = PreviousPresses();

  Future<void> previous() {
    // The position before the screen moves to 0:00: the core decides on it.
    final position = _previousPresses.positionFor(_snap.track?.id, _snap.position, DateTime.now());
    final q = _snap.queue;
    final plan = q == null
        ? const SkipPlan.none()
        : planPrevious(
            ids: _queueIds(q),
            index: _skip.effectiveIndex(q.index),
            position: position,
            repeatAll: q.repeat == RepeatMode.all,
            shuffle: q.shuffle,
          );
    return _skip.run(plan, () async {
      await core.skipPrevious(positionMs: position.inMilliseconds);
    });
  }

  Future<void> skipTo(int index) {
    final q = _snap.queue;
    final plan = q == null
        ? const SkipPlan.none()
        : planSkipTo(ids: _queueIds(q), target: index);
    return _skip.run(plan, () async {
      await core.skipTo(index: index);
    });
  }

  Future<void> stop() async {
    onPersonStopped?.call();
    _wantPlay = false;
    _recovery.cancel('stopped');
    _report(PlayerStatus.paused);
    await _stopInternal();
  }

  // ===========================================================================
  // Volume and audio settings
  // ===========================================================================

  /// Applies normalisation and mono from the app's audio settings.
  Future<void> applyAudioSettings(AudioSettings s) async {
    _audio = s;
    await _syncChannels();
    await _syncAf();
    _applyVolume();
  }

  /// Mono through mpv's `audio-channels` (no audio filter).
  Future<void> _syncChannels() async {
    final a = _audio;
    final platform = _player.platform;
    if (a == null || platform is! mk.NativePlayer) return;
    final want = planAudioOutput(mono: a.mono).channels;
    if (want == _channels) return;
    _channels = want;
    try {
      await platform.setProperty('audio-channels', want);
    } catch (e) {
      appLog('[player] audio-channels not set: ${logSafe('$e')}');
    }
  }

  /// The PC's equaliser, as mpv filters.
  String _eqFilter = '';

  /// False when this engine could not make the filters.
  Future<bool> setEqualiserFilter(String af) async {
    _eqFilter = af;
    await _syncAf();
    return af.isEmpty || _unsupported.isEmpty;
  }

  /// Sets mpv's `af` for mono (phone) or the equaliser (PC), only when the wanted
  /// string differs from what mpv has.
  Future<void> _syncAf() async {
    final a = _audio;
    final platform = _player.platform;
    if (a == null || platform is! mk.NativePlayer) return;
    final change = _af.change(
      _unsupported.strip(isDesktop ? _eqFilter : planAudioOutput(mono: a.mono).af),
    );
    if (change != null) await platform.setProperty('af', change);
  }

  /// A new song starts (open or gapless advance): log once which normalise
  /// mode it gets. Loudness known: gain (in the volume). Unknown: nothing is
  /// done, so the start is never delayed. No filter is ever set for this.
  void _logNormalise(double? lufs) {
    final mode = normaliseModeFor(enabled: _audio?.normalisation ?? false, lufs: lufs);
    appLog(normaliseLogLine(mode, lufs));
  }

  /// The volume the person chose, 0..1 (before normalising and fades).
  double get userVolume => _userVolume;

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

  final _volumeLog = VolumeLog(appLog);

  /// All there is to know about the sound of the song that just started: which
  /// copy it is, what the engine makes of it, and where it goes.
  Future<void> _logSound() async {
    final s = _currentStream;
    if (s == null) return;
    final opened = _openedUrl ?? '';
    final from = opened.startsWith('http://127.0.0.1')
        ? 'saved while it plays'
        : opened.startsWith('http')
        ? 'straight from its source'
        : 'a file on this device';
    final said = [
      'song ${s.trackId}',
      'copy ${s.pluginId} ${logSafe(s.sourceRef)}',
      from,
      'quality ${s.quality.name}',
      if (s.format != null) s.format!.name,
      if (s.bitrateKbps != null) '${s.bitrateKbps} kbps',
      if (_currentLufs != null) '${_currentLufs!.toStringAsFixed(1)} LUFS',
    ];
    final platform = _player.platform;
    if (platform is mk.NativePlayer) {
      const ask = {
        'audio-codec-name': 'codec',
        'audio-params/samplerate': 'Hz',
        'audio-params/channel-count': 'channels',
        'audio-out-params/samplerate': 'Hz out',
        'current-ao': 'way out',
        'volume': 'engine volume',
        'af': 'filters',
        'speed': 'speed',
      };
      for (final e in ask.entries) {
        try {
          final v = await platform.getProperty(e.key);
          if (v.isNotEmpty) said.add('${e.value} $v');
        } catch (_) {}
      }
    }
    if (_eqSession != null) said.add('equaliser session in use');
    appLog('[sound] ${said.join(', ')}');
    if (!SereneNative.onAndroid) return;
    try {
      final phone = await const SereneNative().call<String>('soundState');
      if (phone != null) appLog('[sound] $phone');
    } catch (e) {
      appLog('[sound] the phone says nothing: ${logReason(e)}');
    }
  }

  void _applyVolume() {
    final gain = normalisationGain(
      lufs: _currentLufs,
      enabled: _audio?.normalisation ?? false,
    );
    final v = computeVolume(
      userVolume: _userVolume,
      normGain: gain,
      fadeFactor: _sleepFade * _fadeIn * (_ducked ? _duckedTo : 1.0) * _mixFade * _voiceDuck,
    );
    _volumeLog.note(_silenced ? 0 : v, {
      "Serene's own volume": _userVolume,
      'normalise': gain,
      'the play or pause fade': _fadeIn,
      'the sleep timer': _sleepFade,
      "another app's sound": _ducked ? _duckedTo : 1,
      'the blend into the next song': _mixFade,
      'the DJ voice': _voiceDuck,
      'muted during a skip': _silenced ? 0 : 1,
    }, _lastPosition.inSeconds);
    _emit(_snap.copyWith(volume: v));
    // media_kit uses 0..100; an old song waiting for a skip is muted.
    if (!_disposed) _player.setVolume(_silenced ? 0 : v * 100);
  }

  // ===========================================================================
  // Good starts, scores
  // ===========================================================================

  /// Only a start that leaves most of the song to hear.
  static Duration? _sensibleStart(Duration? at, Track t) {
    if (at == null || at <= Duration.zero) return null;
    final ms = t.durationMs;
    if (ms != null && at.inMilliseconds > ms ~/ 2) return null;
    return at;
  }

  /// The answer came after the song was opened: still go there when it has
  /// only just begun, else leave the song alone.
  Future<void> _lateGoodStart(_GoodStart good, Track track) async {
    final at = _sensibleStart(await good.within(const Duration(milliseconds: 1500)), track);
    if (at == null || _disposed || _book.currentId != track.id || _skip.pending) return;
    if (!_wantPlay || _recovery.isWaiting || _lastPosition > const Duration(milliseconds: 1500)) return;
    _goodStartFor = track.id;
    appLog('[player] moving to the good part (${at.inSeconds} s)');
    await _player.seek(at);
  }

  /// Counts one stop per silence (a stall often turns into waiting).
  void _noteStop(String why) {
    if (_stopNoted || !_wantPlay) return;
    _stopNoted = true;
    unawaited(moments.noteMusicStop(why));
  }

  // ===========================================================================
  // DJ: blend and voice
  // ===========================================================================

  DjVoice _voice() => _djVoice ??= DjVoice(
    line: moments.djLine,
    speak: (t) async => isDesktop ? await speakOnPc(t) : await const SereneNative().call<bool>('speak', {'text': t}) ?? false,
    stopSpeaking: () => isDesktop ? stopSpeakingOnPc() : const SereneNative().call<void>('stopSpeaking'),
    duck: (on) {
      _voiceDuck = on ? 0.3 : 1.0;
      _applyVolume();
    },
    log: appLog,
  );

  Future<void> _askTempos(String? current, String next) async {
    if (current == null) return;
    _bpm.removeWhere((id, _) => id != current && id != next);
    for (final id in [current, next]) {
      if (!_bpm.containsKey(id)) _bpm[id] = (await moments.songSound(id))?.bpm;
    }
  }

  void _feedMixer(Duration p) {
    final dj = _dj ??= DjMixer(host: this, newDeck: _newDeck, log: appLog);
    final q = _snap.queue;
    final next = _preloaded;
    final nextMs = next?.track.durationMs;
    dj.onPosition(
      p,
      _snap.playing && !_recovery.isWaiting
          ? planMix(
              seconds: prefs.djMixSeconds,
              currentId: _book.currentId,
              nextId: next?.track.id,
              duration: _snap.duration,
              nextDuration: _msToDuration(nextMs),
              repeatOne: q?.repeat == RepeatMode.one,
              stopsAfterThis: _snap.sleepEndOfTrack || _snap.sleepFading,
              bpm: _bpm[_book.currentId],
              nextBpm: _bpm[next?.track.id],
            )
          : null,
    );
  }

  MixDeck? _newDeck() {
    final m = _preloadedMedia;
    return m == null ? null : _PlayerDeck(m, _eqSession);
  }

  @override
  Duration get position => _lastPosition;

  @override
  bool get buffering => _snap.buffering;

  @override
  void setMixFade(double f) {
    if (f == _mixFade) return;
    _mixFade = f;
    _applyVolume();
  }

  @override
  double get deckVolume {
    // Before the change `_preloaded` is the deck's song, after it the current one.
    final next = (_dj?.advanced ?? false) ? null : _preloaded;
    return computeVolume(
      userVolume: _userVolume,
      normGain: normalisationGain(
        lufs: next == null ? _currentLufs : _lufsOf(next.track, next.stream),
        enabled: _audio?.normalisation ?? false,
      ),
      fadeFactor: _sleepFade * _fadeIn * (_ducked ? _duckedTo : 1.0) * _voiceDuck,
    );
  }

  @override
  Future<void> moveTo(Duration position) => _player.seek(position);

  // ===========================================================================
  // Equaliser: the way out that has an audio session
  // ===========================================================================

  @override
  Future<bool> useSession(int session) async {
    if (_eqSession == session) return true;
    final platform = _player.platform;
    if (platform is! mk.NativePlayer) return false;
    await _setOutput(platform, session);
    _eqSession = session;
    // Something is loaded already: open the way out again now.
    if (_book.currentId != null) await platform.command(['ao-reload']);
    appLog('[eq] the player now uses the audio session of the equaliser');
    return true;
  }

  static Future<void> _setOutput(mk.NativePlayer p, int session) async {
    await p.setProperty('audiotrack-session-id', '$session');
    // mpv takes the second by itself when the first can't be opened.
    await p.setProperty('ao', 'audiotrack,opensles');
  }

  Future<void> _leaveEqOutput() async {
    _eqSession = null;
    appLog('[eq] this way out failed, back to the normal one without the equaliser');
    final platform = _player.platform;
    if (platform is! mk.NativePlayer) return;
    try {
      await platform.setProperty('ao', 'opensles');
      await platform.command(['ao-reload']);
    } catch (e) {
      appLog('[eq] ${logSafe('$e')}');
    }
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
    if (stream == null || id == null || _playingFromFile()) return;
    final pos = _lastPosition;
    final play = _snap.playing || _wantPlay;
    _expectFrom(pos);
    _book.reset(id);
    _preloaded = null;
    _failureReported = false;
    _endedReported = false;
    _lastPosition = pos;
    final media = await _mediaFor(stream, start: pos);
    _openedUrl = media.uri;
    _preloadedOpenedUrl = null;
    final gen = _gate.bump();
    await _prepareOpen(media.uri);
    await _player.open(mk.Playlist([media]), play: play);
    _gate.opened(gen);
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
    _volumeLog.dispose();
    _disposed = true;
    _dj?.abort('closing', keepPlace: false);
    _djVoice?.stop();
    _dropTimer?.cancel();
    _stallTimer?.cancel();
    _recovery.dispose();
    _reportTimer?.cancel();
    _softTimer?.cancel();
    _fadeInTimer?.cancel();
    _stuckTimer?.cancel();
    _startReopenTimer?.cancel();
    for (final s in _subs) {
      await s.cancel();
    }
    await _prefsChanges.close();
    await _snapshots.close();
    await MpvGuard.close(_player);
  }

  /// A start-time / fallback line, written next to the core's own log
  /// (`files/core-log.txt`), because some phones hide app logcat lines.
  static void _timing(String line) {
    final text = '[app] ${logSafe(line)}';
    debugPrint(text);
    if (AppLog.file != null) return; // the app's own log has it
    getApplicationSupportDirectory()
        .then((dir) {
          final t = DateTime.now().toIso8601String().substring(11, 23);
          return File(
            '${dir.path}${Platform.pathSeparator}core-log.txt',
          ).writeAsString('$t $text\n', mode: FileMode.append);
        })
        .ignore();
  }

  static Duration? _msToDuration(int? ms) =>
      ms == null ? null : Duration(milliseconds: ms);
}

/// The core's answer about a good start, with a limit on how long it is waited
/// for, counted from when it was asked.
class _GoodStart {
  _GoodStart(this._answer);
  final Future<Duration?> _answer;
  final Stopwatch _since = Stopwatch()..start();

  /// Within 0.15 s of asking.
  Future<Duration?> soon() => within(const Duration(milliseconds: 150));

  Future<Duration?> within(Duration limit) {
    final left = limit - _since.elapsed;
    return _answer.timeout(left > Duration.zero ? left : Duration.zero, onTimeout: () => null);
  }
}

/// The blend's own small player: made for one change of song, then thrown away.
class _PlayerDeck implements MixDeck {
  _PlayerDeck(this._media, this._eqSession);

  final mk.Media _media;
  final int? _eqSession;
  final mk.Player _p = mk.Player();

  @override
  Future<void> prepare() async {
    await MpvGuard.watch(_p);
    final platform = _p.platform;
    if (platform is mk.NativePlayer) {
      // The same care as the main player: no pictures, no side files, little memory.
      for (final e in const {
        'vid': 'no',
        'sub-auto': 'no',
        'audio-file-auto': 'no',
        'cover-art-auto': 'no',
        'demuxer-max-bytes': '4MiB',
        'demuxer-max-back-bytes': '1MiB',
      }.entries) {
        await platform.setProperty(e.key, e.value);
      }
      for (final e in openOptionsFor(openKindOf(_media.uri)).entries) {
        await platform.setProperty(e.key, e.value);
      }
      if (_eqSession != null) await SerenePlayer._setOutput(platform, _eqSession!);
    }
    final ready = _p.stream.duration.firstWhere((d) => d > Duration.zero);
    ready.ignore(); // closed before it loaded: not an error to report
    await _p.open(_media, play: false);
    await ready.timeout(const Duration(seconds: 6));
  }

  @override
  Future<void> play() => _p.play();
  @override
  Future<void> setVolume(double v) => _p.setVolume(v * 100);
  @override
  Future<void> setRate(double r) => _p.setRate(r);
  @override
  Duration get position => _p.state.position;
  @override
  Future<void> dispose() => MpvGuard.close(_p);
}
