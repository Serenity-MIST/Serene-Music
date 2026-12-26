/// What the player does when a song fails to play.
///
/// A network blip must never change the song. This file holds the rules and
/// has no media_kit or bridge code in it, so tests can run it with fakes:
///
/// * [classifyPlayerError] sorts a failure into network / definite / unknown.
/// * [PlaybackRecovery] decides: wait for the connection (same song, same
///   position, retry with backoff, retry at once when the connection comes
///   back) or report a definite failure so the core moves on.
/// * Local files never wait for the network; their errors are definite.
/// * "Couldn't play <title>, skipped" is shown at most once per burst.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

/// The text of the core's `Error` update while it waits for the connection
/// instead of skipping (same text as `WAITING_FOR_NETWORK` in `player.rs`).
const String waitingForNetworkMessage = 'Waiting for connection';

/// What a failure tells us about the cause.
enum FailureKind {
  /// The connection's fault: never skip, wait and retry.
  network,

  /// The song's fault (gone, blocked, can't be decoded): move on.
  definite,

  /// Can't tell from the message: look at the connection.
  unknown,
}

/// HTTP statuses that say the item is gone, private, blocked or the link is
/// no longer allowed. A new stream (or the next song) is the answer.
const Set<int> _goneStatuses = {401, 403, 404, 410, 451};

const List<String> _strongNetwork = [
  'timed out',
  'timeout',
  'connection reset',
  'connection refused',
  'connection closed',
  'connection aborted',
  'connection lost',
  'network is unreachable',
  'network unreachable',
  'no route to host',
  'host is unreachable',
  'unable to resolve',
  'could not resolve',
  'name or service not known',
  'name resolution',
  'failed to resolve',
  'unknownhost',
  'no address associated',
  'broken pipe',
  'ffurl_read',
  'tcp:',
  'socketexception',
  'sockettimeout',
  'offline',
  'no internet',
  'network error',
];

const List<String> _definite = [
  'unrecognized file format',
  'failed to recognize file format',
  'invalid data found',
  'could not open codec',
  'no audio',
  'unsupported codec',
  'unsupported format',
  'decoder',
  'corrupt',
  'moov atom not found',
  'not found',
  'gone',
  'forbidden',
  'private',
  'removed',
  'unavailable',
  'blocked',
  'copyright',
  'age-restricted',
  'not allowed',
];

const List<String> _weakNetwork = [
  'failed to open',
  'http error',
  'server returned',
  'input/output error',
  'i/o error',
  'end of file',
  'tls',
  'ssl',
  'protocol',
  'ffurl',
  'loading failed',
];

/// Sorts a player / mpv / ffmpeg failure message. Order matters: an HTTP
/// status that says "gone" wins, then clear connection words, then clear
/// "this file is bad" words, then the vaguer connection words.
FailureKind classifyPlayerError(String message) {
  final m = message.toLowerCase().trim();
  if (m.isEmpty) return FailureKind.unknown;
  for (final r in [
    RegExp(r'(?:http error|server returned|status|http)[^0-9]{0,12}(\d{3})'),
    RegExp(r'\b(\d{3}) (?:not found|forbidden|gone|unauthorized)'),
  ]) {
    final status = int.tryParse(r.firstMatch(m)?.group(1) ?? '');
    if (status == null) continue;
    if (_goneStatuses.contains(status)) return FailureKind.definite;
    // Server trouble or throttling: try again later, the song is fine.
    if (status == 408 || status == 429 || status >= 500) {
      return FailureKind.network;
    }
  }
  if (_strongNetwork.any(m.contains)) return FailureKind.network;
  if (_definite.any(m.contains)) return FailureKind.definite;
  if (_weakNetwork.any(m.contains)) return FailureKind.network;
  return FailureKind.unknown;
}

/// A downloaded or local file: `file://`, `content://` or a plain path.
/// Never goes into the network-waiting path.
bool isLocalUrl(String? url) {
  if (url == null || url.isEmpty) return false;
  final u = url.trim().toLowerCase();
  if (u.startsWith('file:') || u.startsWith('content:')) return true;
  return !u.contains('://');
}

/// Retry delays while waiting for the connection: 1, 2, 4, 8, 15 and 30 s, then
/// a minute each time. The connection coming back cuts any of them short.
Duration networkRetryDelay(int index) {
  const steps = [1, 2, 4, 8, 15, 15, 30, 30, 60, 60, 60, 120, 120, 300];
  return Duration(seconds: steps[index.clamp(0, steps.length - 1)]);
}

/// Matches the core's "Couldn't play <title>, skipped" message.
final RegExp _skippedText = RegExp(r"^Couldn't play .+, skipped$");

/// True for the core's skipped-song message.
bool isSkippedMessage(String message) => _skippedText.hasMatch(message.trim());

/// The core's words when the song can't be played and there is no next song to
/// go to: `Couldn't play "<title>": <why>`.
final RegExp _gaveUpText = RegExp(r'''^Couldn't play ".*": ''', dotAll: true);

class PlaybackRecovery {
  PlaybackRecovery({
    required this.hasTrack,
    required this.isLocal,
    required this.position,
    required this.wantsToPlay,
    required this.isOnline,
    required this.reportFailure,
    required this.retry,
    required this.showMessage,
    required this.log,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? now,
    this.attemptTimeout = const Duration(seconds: 25),
    this.restoreGrace = const Duration(seconds: 4),
    this.messageGap = const Duration(seconds: 4),
  }) : _sleep = sleep ?? Future<void>.delayed,
       _now = now ?? DateTime.now;

  /// A song is loaded.
  final bool Function() hasTrack;

  /// The loaded stream is a local file.
  final bool Function() isLocal;

  /// Where the song is now.
  final Duration Function() position;

  /// Was the person playing (not paused) before the failure?
  final bool Function() wantsToPlay;

  /// Is the network really usable? (connectivity says online and a probe
  /// of the stream's host works.) Only asked when the message can't tell.
  final Future<bool> Function() isOnline;

  /// Tell the core this stream failed for good (it tries another source or
  /// skips the song).
  final void Function(String why, Duration position) reportFailure;

  /// One retry while waiting: re-resolve the song and reopen it at
  /// [position]; play only if [play].
  final Future<void> Function(Duration position, bool play) retry;

  /// Shows one plain line to the person.
  final void Function(String text) showMessage;

  /// Writes a `[player] ...` log line.
  final void Function(String line) log;

  final Future<void> Function(Duration) _sleep;
  final DateTime Function() _now;

  /// How long one retry has to start sound before it counts as failed.
  final Duration attemptTimeout;

  /// A song already opened again when the connection comes back has this long
  /// to be heard before it is opened once more (it used to start over).
  final Duration restoreGrace;

  /// At most one "skipped" message in this time.
  final Duration messageGap;

  /// True while the song waits for the connection.
  final ValueNotifier<bool> waiting = ValueNotifier<bool>(false);

  bool get isWaiting => waiting.value;

  /// Position the song resumes from (kept from when the wait started).
  Duration get savedPosition => _saved;

  Duration _saved = Duration.zero;
  bool _deciding = false;
  int _epoch = 0;
  int _retries = 0;
  int _restores = 0;
  int _handledRestores = 0;
  DateTime? _waitStarted;
  Completer<void>? _wake;
  Completer<bool>? _outcome;
  DateTime? _lastMessageAt;

  // ---------------------------------------------------------------------
  // A stream failed
  // ---------------------------------------------------------------------

  /// The player reported a failure. [message] is what mpv / the player said
  /// (or a short description of the symptom); [why] is the log text and
  /// [position] overrides where the song was (when the player already moved
  /// on to another entry). [still] says whether that stream is still the one
  /// loaded (looking at the connection takes a while).
  Future<void> onFailure(
    String message, {
    String? why,
    Duration? position,
    bool Function()? still,
  }) async {
    if (!hasTrack()) return;
    if (isWaiting) {
      attemptFailed();
      return;
    }
    if (_deciding) return;
    _deciding = true;
    try {
      final reason = why ?? message;
      if (isLocal()) {
        reportFailure(reason, position ?? this.position());
        return;
      }
      var kind = classifyPlayerError(message);
      if (kind == FailureKind.unknown) {
        final online = await isOnline();
        if (isWaiting || !hasTrack() || still?.call() == false) return;
        kind = online ? FailureKind.definite : FailureKind.network;
      }
      if (kind == FailureKind.network) {
        _enterWaiting(reason, position ?? this.position());
      } else {
        reportFailure(reason, position ?? this.position());
      }
    } finally {
      _deciding = false;
    }
  }

  /// The core said something with an `Error` update. Handles its "waiting
  /// for connection" and "skipped" texts; anything else is not ours.
  void onCoreMessage(String message, {Duration? position}) {
    if (message == waitingForNetworkMessage) {
      if (isWaiting) {
        attemptFailed();
      } else {
        _enterWaiting('the core has no connection', position ?? this.position());
      }
    } else if (isSkippedMessage(message)) {
      _showSkipped(message.trim());
    } else if (isWaiting && _gaveUpText.hasMatch(message)) {
      // The internet works after all and no source has the song. Without a
      // next song to go to, waiting on would never end.
      cancel('no source has the song');
      showMessage(message.trim());
    }
  }

  void _showSkipped(String text) {
    final now = _now();
    final last = _lastMessageAt;
    if (last != null && now.difference(last) < messageGap) {
      log('skipped track (message held back, one at a time): $text');
      return;
    }
    _lastMessageAt = now;
    log('skipped track: $text');
    showMessage(text);
  }

  // ---------------------------------------------------------------------
  // Waiting
  // ---------------------------------------------------------------------

  void _enterWaiting(String reason, Duration at) {
    if (isWaiting) return;
    _epoch++;
    _saved = at;
    _retries = 0;
    _handledRestores = _restores;
    _waitStarted = _now();
    waiting.value = true;
    log('network wait started ($reason) at ${at.inSeconds}s');
    unawaited(_loop(_epoch));
  }

  Future<void> _loop(int epoch) async {
    // [n] picks the next delay. A try whose link opened proves the connection
    // is there, so the delays start short again (a little less short each time).
    var n = 0, opened = 0, tries = 0;
    while (_epoch == epoch && isWaiting) {
      // A restore that arrived during the last try skips the delay.
      if (_restores == _handledRestores) {
        await _sleepOrWake(networkRetryDelay(n));
      }
      if (_epoch != epoch || !isWaiting) return;
      _handledRestores = _restores;
      n++;
      _retries = ++tries;
      final nr = tries;
      log('network retry $nr');
      final outcome = _outcome = Completer<bool>();
      final wake = _wake = Completer<void>();
      var asked = false;
      unawaited(() async {
        try {
          await retry(_saved, wantsToPlay());
          asked = true;
        } catch (e) {
          log('network retry $nr failed: $e');
          if (!outcome.isCompleted) outcome.complete(false);
        }
      }());
      // The try ends when it fails, times out, or the connection comes back
      // (a try that began before that is given up and redone at once).
      await Future.any<bool>([
        outcome.future,
        _sleep(attemptTimeout).then((_) => false),
        wake.future.then((_) => false),
      ]);
      if (wake.isCompleted && asked && !outcome.isCompleted && _epoch == epoch && isWaiting) {
        await Future.any<void>([outcome.future, _sleep(restoreGrace)]);
      }
      if (asked) n = ++opened;
    }
  }

  Future<void> _sleepOrWake(Duration d) {
    final wake = _wake = Completer<void>();
    return Future.any<void>([_sleep(d), wake.future]);
  }

  /// The connection came back: retry at once, whether the loop is in its
  /// delay or in the middle of a try that began while it was gone.
  void connectivityRestored() {
    if (!isWaiting) return;
    log('connection restored, retrying now');
    _restores++;
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }

  /// The last retry did not work (error, no sound): the loop goes on.
  void attemptFailed() {
    final o = _outcome;
    if (o != null && !o.isCompleted) o.complete(false);
  }

  /// Sound is playing again (or the paused song is loaded again).
  void recovered() {
    if (!isWaiting) return;
    final ms = _now().difference(_waitStarted ?? _now()).inMilliseconds;
    log('network recovered after $ms ms ($_retries retries)');
    _finish();
    final o = _outcome;
    if (o != null && !o.isCompleted) o.complete(true);
  }

  /// The person chose something else (another song, stop): stop waiting.
  void cancel(String reason) {
    if (!isWaiting) return;
    log('network wait cancelled ($reason)');
    _finish();
    final o = _outcome;
    if (o != null && !o.isCompleted) o.complete(false);
  }

  void _finish() {
    _epoch++;
    waiting.value = false;
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
  }

  void dispose() {
    _epoch++;
    final w = _wake;
    if (w != null && !w.isCompleted) w.complete();
    waiting.dispose();
  }
}
