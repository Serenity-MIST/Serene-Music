import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/network_wait.dart';

/// The recovery rules with fakes: no media_kit, no bridge, no real timers.
class _Harness {
  _Harness() {
    r = PlaybackRecovery(
      hasTrack: () => hasTrack,
      isLocal: () => local,
      position: () => pos,
      wantsToPlay: () => play,
      isOnline: () async => online,
      reportFailure: (why, p) => reports.add((why, p)),
      retry: (p, pl) async {
        retries.add((p, pl));
        await onRetry?.call(retries.length);
      },
      showMessage: messages.add,
      log: logs.add,
      sleep: _sleep,
      now: () => clock,
      attemptTimeout: attemptTimeout,
    );
  }

  final Duration attemptTimeout = const Duration(seconds: 25);
  late final PlaybackRecovery r;

  bool hasTrack = true;
  bool local = false;
  bool online = true;
  bool play = true;
  Duration pos = const Duration(seconds: 83);
  DateTime clock = DateTime(2026, 12, 8, 12);

  /// When true, backoff sleeps never end by themselves (only a wake does).
  bool blockBackoff = false;

  final reports = <(String, Duration)>[];
  final retries = <(Duration, bool)>[];
  final messages = <String>[];
  final logs = <String>[];
  final sleeps = <Duration>[];
  Future<void> Function(int attempt)? onRetry;

  Future<void> _sleep(Duration d) {
    if (d == attemptTimeout) return Completer<void>().future; // never
    sleeps.add(d);
    return blockBackoff ? Completer<void>().future : Future<void>.value();
  }
}

void main() {
  group('classifyPlayerError', () {
    test('connection trouble is a network error', () {
      for (final m in [
        'ffurl_read: Connection reset by peer',
        'tcp: Connection timed out',
        'Failed to open https://rr3.example.com/videoplayback',
        'HTTP error 503 Service Unavailable',
        'Server returned 500 Internal Server Error',
        'Unable to resolve host "rr3.example.com"',
        'SocketException: Network is unreachable',
        'Input/output error',
      ]) {
        expect(classifyPlayerError(m), FailureKind.network, reason: m);
      }
    });

    test('a gone, blocked or undecodable song is definite', () {
      for (final m in [
        'HTTP error 404 Not Found',
        'HTTP error 410 Gone',
        'Server returned 403 Forbidden',
        'HTTP error 451',
        'Failed to recognize file format.',
        'Invalid data found when processing input',
        'This video has been removed by the uploader',
        'Video unavailable: private video',
        'Could not open codec',
      ]) {
        expect(classifyPlayerError(m), FailureKind.definite, reason: m);
      }
    });

    test('no message, or one that says nothing, is unknown', () {
      expect(classifyPlayerError(''), FailureKind.unknown);
      expect(classifyPlayerError('stream ended early'), FailureKind.unknown);
      expect(classifyPlayerError('no sound after 20 s'), FailureKind.unknown);
    });
  });

  group('helpers', () {
    test('local files are file:, content: and plain paths', () {
      expect(isLocalUrl('file:///storage/emulated/0/Music/a.mp3'), isTrue);
      expect(isLocalUrl('content://media/external/audio/1'), isTrue);
      expect(isLocalUrl('/data/user/0/app/files/a.m4a'), isTrue);
      expect(isLocalUrl('https://rr3.example.com/a'), isFalse);
      expect(isLocalUrl('http://10.255.255.1/x.mp3'), isFalse);
      expect(isLocalUrl(null), isFalse);
    });

    test('the retry delays are 1, 2, 4, 8, 15, 30 s, a minute, then up to five', () {
      expect(
        [for (var i = 0; i < 16; i++) networkRetryDelay(i).inSeconds],
        [1, 2, 4, 8, 15, 15, 30, 30, 60, 60, 60, 120, 120, 300, 300, 300],
      );
    });

    test('the skipped message is recognised', () {
      expect(isSkippedMessage("Couldn't play Blue in Green, skipped"), isTrue);
      expect(isSkippedMessage('Waiting for connection'), isFalse);
      expect(isSkippedMessage('Song 12 is not in the library.'), isFalse);
    });
  });

  group('a network error', () {
    test('keeps the song, waits, backs off, resumes at the saved position', () async {
      final h = _Harness();
      // Recovery works on the 7th try.
      h.onRetry = (n) async {
        h.pos = Duration.zero; // the player reset its own position
        if (n < 7) {
          h.r.attemptFailed();
        } else {
          h.r.recovered();
        }
      };
      await h.r.onFailure('ffurl_read: Connection reset by peer');
      expect(h.r.isWaiting, isTrue);
      expect(h.r.waiting.value, isTrue);
      expect(h.reports, isEmpty, reason: 'a blip must not reach the skip path');
      expect(h.r.savedPosition, const Duration(seconds: 83));

      await pumpEventQueue();

      expect(h.sleeps.map((d) => d.inSeconds), [1, 2, 4, 8, 15, 15, 30]);
      expect(h.retries.length, 7);
      expect(
        h.retries.every((t) => t.$1 == const Duration(seconds: 83) && t.$2),
        isTrue,
        reason: 'every retry resumes the same song at 1:23 and plays',
      );
      expect(h.r.isWaiting, isFalse);
      expect(h.reports, isEmpty);
      expect(h.messages, isEmpty);
      expect(h.logs.where((l) => l.startsWith('network wait started')).length, 1);
      expect(h.logs.where((l) => l.startsWith('network retry')).length, 7);
      expect(h.logs.any((l) => l.startsWith('network recovered after')), isTrue);
    });

    test('a link that opened and broke again is tried again soon', () async {
      final h = _Harness();
      final done = Completer<void>();
      h.onRetry = (n) async {
        if (n <= 6) throw 'no connection';
        if (n == 7) {
          // Opened, then the stream broke.
          Timer.run(h.r.attemptFailed);
          return;
        }
        if (!done.isCompleted) done.complete();
      };
      await h.r.onFailure('tcp: Connection timed out');
      await done.future;
      expect(h.sleeps.take(8).map((d) => d.inSeconds), [1, 2, 4, 8, 15, 15, 30, 2]);
      h.r.recovered();
    });

    test('a paused song stays paused after the recovery', () async {
      final h = _Harness()..play = false;
      h.onRetry = (_) async => h.r.recovered();
      await h.r.onFailure('tcp: Connection timed out');
      await pumpEventQueue();
      expect(h.retries, [(const Duration(seconds: 83), false)]);
    });

    test('the connection coming back retries at once', () async {
      final h = _Harness()..blockBackoff = true;
      h.onRetry = (_) async => h.r.recovered();
      await h.r.onFailure('Failed to open https://example.com/a');
      await pumpEventQueue();
      expect(h.r.isWaiting, isTrue);
      expect(h.retries, isEmpty, reason: 'still inside the 1 s delay');

      h.r.connectivityRestored();
      await pumpEventQueue();

      expect(h.retries, [(const Duration(seconds: 83), true)]);
      expect(h.r.isWaiting, isFalse);
      expect(h.reports, isEmpty);
    });

    test('the connection coming back during a try retries at once, same position', () async {
      final h = _Harness();
      final stuck = Completer<void>();
      h.onRetry = (n) async {
        if (n == 1) {
          // A try to an unreachable address: it never answers.
          h.pos = Duration.zero;
          await stuck.future;
        } else {
          h.r.recovered();
        }
      };
      await h.r.onFailure('tcp: Connection timed out');
      await pumpEventQueue();
      expect(h.retries.length, 1);
      expect(h.sleeps.map((d) => d.inSeconds), [1]);

      // The drop window ends while that try is still in flight.
      h.clock = h.clock.add(const Duration(seconds: 20));
      h.r.connectivityRestored();
      await pumpEventQueue();

      expect(h.retries.length, 2, reason: 'the next try starts at once');
      expect(h.sleeps.map((d) => d.inSeconds), [1], reason: 'no new delay');
      expect(h.retries.last, (const Duration(seconds: 83), true));
      expect(h.r.isWaiting, isFalse);
      expect(h.reports, isEmpty, reason: 'a network error never skips');
      expect(
        h.logs.any((l) => l.startsWith('network recovered after 20000 ms')),
        isTrue,
      );
      stuck.complete();
    });

    test('a song opened just before the connection came back is not opened twice', () async {
      final h = _Harness();
      await h.r.onFailure('tcp: Connection timed out');
      h.blockBackoff = true;
      await pumpEventQueue();
      expect(h.retries, hasLength(1));
      h.r.connectivityRestored();
      await pumpEventQueue();
      expect(h.sleeps.last, h.r.restoreGrace);
      expect(h.retries, hasLength(1), reason: 'it gets a moment to be heard');
      h.r.recovered();
      await pumpEventQueue();
      expect(h.retries, hasLength(1));
    });

    test('a failure of a song that was left meanwhile does nothing', () async {
      final h = _Harness()..online = false;
      await h.r.onFailure('odd', still: () => false);
      expect(h.r.isWaiting, isFalse);
      expect(h.reports, isEmpty);
    });

    test('no source has the last song: the waiting ends and says why', () async {
      final h = _Harness()..blockBackoff = true;
      h.r.onCoreMessage(waitingForNetworkMessage);
      expect(h.r.isWaiting, isTrue);
      const why = 'Couldn\'t play "Song": no source could play this song: Song';
      h.r.onCoreMessage(why);
      expect(h.r.isWaiting, isFalse);
      expect(h.messages, [why]);
      // Not waiting: whoever asked for the song shows it.
      h.r.onCoreMessage(why);
      expect(h.messages, hasLength(1));
    });

    test('more errors while waiting only fail the current try', () async {
      final h = _Harness();
      h.onRetry = (n) async {
        if (n == 1) {
          await h.r.onFailure('ffurl_read: timed out'); // error of the retry
        } else {
          h.r.recovered();
        }
      };
      await h.r.onFailure('ffurl_read: timed out');
      await pumpEventQueue();
      expect(h.retries.length, 2);
      expect(h.reports, isEmpty);
      expect(h.logs.where((l) => l.startsWith('network wait started')).length, 1);
    });

    test('an unclear failure with no connection waits', () async {
      final h = _Harness()..online = false;
      h.onRetry = (_) async => h.r.recovered();
      await h.r.onFailure('no sound after 20 s');
      expect(h.r.isWaiting, isTrue);
      expect(h.reports, isEmpty);
    });

    test('an unclear failure with the network up is a track failure', () async {
      final h = _Harness();
      await h.r.onFailure('no sound after 20 s', why: 'no sound after 20 s');
      expect(h.r.isWaiting, isFalse);
      expect(h.reports.length, 1);
      expect(h.reports.single.$1, 'no sound after 20 s');
    });

    test('the core waiting for the connection starts the wait too', () async {
      final h = _Harness();
      h.onRetry = (_) async => h.r.recovered();
      h.r.onCoreMessage(waitingForNetworkMessage, position: const Duration(seconds: 5));
      expect(h.r.isWaiting, isTrue);
      expect(h.r.savedPosition, const Duration(seconds: 5));
      await pumpEventQueue();
      expect(h.retries.single.$1, const Duration(seconds: 5));
      expect(h.reports, isEmpty);
    });

    test('choosing another song cancels the wait', () async {
      final h = _Harness()..blockBackoff = true;
      await h.r.onFailure('tcp: Connection reset');
      h.r.cancel('another song was started');
      await pumpEventQueue();
      expect(h.r.isWaiting, isFalse);
      expect(h.retries, isEmpty);
    });
  });

  group('a definite failure', () {
    test('a decode error skips: one report, one message', () async {
      final h = _Harness();
      await h.r.onFailure('Failed to recognize file format.');
      expect(h.r.isWaiting, isFalse);
      expect(h.reports.length, 1);
      // The core skips and says so; a burst of the same news shows once.
      const text = "Couldn't play Blue in Green, skipped";
      h.r.onCoreMessage(text);
      h.r.onCoreMessage(text);
      h.r.onCoreMessage("Couldn't play So What, skipped");
      expect(h.messages, [text]);
      expect(h.logs.any((l) => l.startsWith('skipped track')), isTrue);
    });

    test('a gone song (HTTP 404) skips', () async {
      final h = _Harness();
      await h.r.onFailure('HTTP error 404 Not Found');
      expect(h.reports.length, 1);
      expect(h.r.isWaiting, isFalse);
      expect(h.retries, isEmpty);
    });

    test('a later skip, after the gap, shows its own message', () async {
      final h = _Harness();
      h.r.onCoreMessage("Couldn't play A, skipped");
      h.clock = h.clock.add(const Duration(seconds: 5));
      h.r.onCoreMessage("Couldn't play B, skipped");
      expect(h.messages, ["Couldn't play A, skipped", "Couldn't play B, skipped"]);
    });

    test('other core errors show nothing', () {
      final h = _Harness();
      h.r.onCoreMessage('Song 12 is not in the library.');
      expect(h.messages, isEmpty);
      expect(h.r.isWaiting, isFalse);
    });
  });

  group('a local file', () {
    test('never waits for the network, even for a network-looking error', () async {
      final h = _Harness()..local = true;
      await h.r.onFailure('ffurl_read: Connection reset by peer');
      expect(h.r.isWaiting, isFalse);
      expect(h.reports.length, 1);
      expect(h.retries, isEmpty);
    });

    test('a local decode error is a track failure', () async {
      final h = _Harness()..local = true;
      await h.r.onFailure('Invalid data found when processing input');
      expect(h.reports.length, 1);
      expect(h.r.isWaiting, isFalse);
    });

    test('an unclear local failure never even checks the network', () async {
      final h = _Harness()
        ..local = true
        ..online = false;
      await h.r.onFailure('no sound after 20 s');
      expect(h.reports.length, 1);
      expect(h.r.isWaiting, isFalse);
    });
  });
}
