import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show QueueItem, QueueOrigin, QueueState, RepeatMode, Track;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/player/skip_preview.dart';

Track t(String id, {int? ms = 200000}) => Track(
  id: id,
  title: 'Song $id',
  artists: const [],
  artistDisplay: 'Artist',
  durationMs: ms,
  genres: const [],
  credits: const [],
  isLocal: false,
);

const ids = ['a', 'b', 'c'];

QueueState queueAt(int index) => QueueState(
  items: [for (final i in ids) QueueItem(uid: 'u$i', trackId: i, origin: QueueOrigin.context)],
  index: index,
  shuffle: false,
  repeat: RepeatMode.off,
  positionMs: 0,
  updatedAt: 0,
);

void main() {
  group('planNext', () {
    test('next song in the queue', () {
      final p = planNext(ids: ids, index: 0, repeatAll: false);
      expect((p.kind, p.index, p.trackId), (SkipKind.switchTo, 1, 'b'));
    });
    test('at the end with repeat all wraps to the first', () {
      final p = planNext(ids: ids, index: 2, repeatAll: true);
      expect((p.kind, p.index, p.trackId), (SkipKind.switchTo, 0, 'a'));
    });
    test('at the end without repeat all: the core decides', () {
      expect(planNext(ids: ids, index: 2, repeatAll: false).kind, SkipKind.none);
    });
    test('empty queue: the core decides', () {
      expect(planNext(ids: const [], index: 0, repeatAll: true).kind, SkipKind.none);
    });
  });

  group('planPrevious', () {
    test('more than 3 s in restarts the song', () {
      final p = planPrevious(ids: ids, index: 1, position: const Duration(seconds: 4));
      expect(p.kind, SkipKind.restart);
    });
    test('exactly 3 s goes back a song (core: position <= 3000)', () {
      final p = planPrevious(ids: ids, index: 1, position: const Duration(seconds: 3));
      expect((p.kind, p.trackId), (SkipKind.switchTo, 'a'));
    });
    test('3 s or less goes to the song before', () {
      final p = planPrevious(ids: ids, index: 2, position: const Duration(seconds: 1));
      expect((p.kind, p.index, p.trackId), (SkipKind.switchTo, 1, 'b'));
    });
    test('at the first song restarts it', () {
      final p = planPrevious(ids: ids, index: 0, position: const Duration(seconds: 1));
      expect(p.kind, SkipKind.restart);
    });
  });

  test('previous on the first song goes round with repeat all', () {
    const early = Duration(seconds: 1);
    expect(planPrevious(ids: ids, index: 0, position: early, repeatAll: true).trackId, ids.last);
    expect(planPrevious(ids: ids, index: 0, position: early, repeatAll: true, shuffle: true).kind, SkipKind.none);
    expect(planPrevious(ids: const ['a'], index: 0, position: early, repeatAll: true).kind, SkipKind.restart);
  });

  test('previous again soon after a restart goes back a song', () {
    final p = PreviousPresses();
    final t = DateTime(2026, 12, 24, 12);
    const far = Duration(minutes: 2);
    expect(p.positionFor('b', far, t), far, reason: 'the first press restarts');
    expect(p.positionFor('b', const Duration(seconds: 4), t.add(const Duration(seconds: 4))), Duration.zero);
    expect(p.positionFor('a', far, t.add(const Duration(seconds: 5))), far, reason: 'another song');
    expect(p.positionFor('a', far, t.add(const Duration(minutes: 1))), far, reason: 'long after');
  });

  test('planSkipTo picks the item, or leaves it to the core when outside', () {
    expect(planSkipTo(ids: ids, target: 2).trackId, 'c');
    expect(planSkipTo(ids: ids, target: 9).kind, SkipKind.none);
  });

  group('TrackCache', () {
    test('keeps about max songs, dropping the least recently used', () {
      final c = TrackCache(max: 3);
      for (final id in ['1', '2', '3']) {
        c.put(t(id));
      }
      c.get('1'); // 1 is fresh again
      c.put(t('4'));
      expect(c.length, 3);
      expect(c.get('2'), isNull);
      expect(c.get('1'), isNotNull);
      expect(c.get('4'), isNotNull);
    });
  });

  group('SkipPreview', () {
    late PlayerSnapshot snap;
    late List<PlayerSnapshot> writes;
    late List<bool> mutes;
    late TrackCache cache;
    Track? preloaded;
    int seeks = 0;
    int stops = 0;
    Future<Track?> Function(String) lookup = (_) async => null;

    SkipPreview make({Duration safety = const Duration(seconds: 4)}) => SkipPreview(
      read: () => snap,
      write: (s) {
        snap = s;
        writes.add(s);
      },
      lookup: (id) => lookup(id),
      cache: cache,
      preloadedTrack: () => preloaded,
      silence: mutes.add,
      seekToStart: () async => seeks++,
      stopOld: () async => stops++,
      safety: safety,
    );

    setUp(() {
      snap = PlayerSnapshot(
        track: t('a', ms: 100000),
        position: const Duration(seconds: 50),
        duration: const Duration(seconds: 100),
        playing: true,
        lastError: 'old problem',
      );
      writes = [];
      mutes = [];
      cache = TrackCache();
      preloaded = null;
      seeks = 0;
      stops = 0;
      lookup = (_) async => null;
    });

    test('next with the details in hand: shown at once, old sound muted', () async {
      preloaded = t('b', ms: 180000);
      final p = make();
      final core = Completer<void>();
      final run = p.run(planNext(ids: ids, index: 0, repeatAll: false), () => core.future);
      // Nothing of the core has happened yet:
      expect(snap.track!.id, 'b');
      expect(snap.position, Duration.zero);
      expect(snap.duration, const Duration(seconds: 180));
      expect(snap.buffering, isTrue);
      expect(snap.lastError, isNull);
      expect(mutes, [true]);
      expect(p.pending, isTrue);
      core.complete();
      await run;
      p.confirm();
      p.settle();
      expect(p.pending, isFalse);
      expect(mutes, [true, false]);
    });

    test('details from the cache', () async {
      cache.put(t('b', ms: 111000));
      final p = make();
      await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
      expect(snap.track!.id, 'b');
      expect(snap.duration, const Duration(milliseconds: 111000));
      p.settle();
    });

    test('details from the lookup arrive later; the core call is not held up', () async {
      final late = Completer<Track?>();
      lookup = (_) => late.future;
      final p = make();
      var coreCalled = false;
      final run = p.run(planNext(ids: ids, index: 0, repeatAll: false), () async => coreCalled = true);
      await run;
      expect(coreCalled, isTrue);
      expect(snap.track!.id, 'a', reason: 'no details yet, the old song stays on screen');
      expect(snap.buffering, isTrue);
      expect(mutes, [true], reason: 'the old sound is muted anyway');
      late.complete(t('b'));
      await Future<void>.delayed(Duration.zero);
      expect(snap.track!.id, 'b');
      expect(snap.position, Duration.zero);
      expect(cache.get('b'), isNotNull);
      p.settle();
    });

    test('late details are dropped once the core has settled the switch', () async {
      final late = Completer<Track?>();
      lookup = (_) => late.future;
      final p = make();
      await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
      p.confirm();
      p.settle();
      final seen = writes.length;
      late.complete(t('b'));
      await Future<void>.delayed(Duration.zero);
      expect(writes.length, seen);
    });

    test('next at the end with no repeat: no switch, the core runs alone', () async {
      final p = make();
      var called = false;
      await p.run(planNext(ids: ids, index: 2, repeatAll: false), () async => called = true);
      expect(called, isTrue);
      expect(writes, isEmpty);
      expect(mutes, isEmpty);
      expect(p.pending, isFalse);
    });

    test('previous after 3 s seeks back at once, no switch', () async {
      final p = make();
      var called = false;
      await p.run(
        planPrevious(ids: ids, index: 1, position: const Duration(seconds: 50)),
        () async => called = true,
      );
      expect(seeks, 1);
      expect(called, isTrue);
      expect(p.pending, isFalse);
      expect(mutes, isEmpty);
    });

    test('previous within 3 s shows the song before', () async {
      preloaded = null;
      cache.put(t('a'));
      snap = snap.copyWith(position: const Duration(seconds: 1));
      final p = make();
      await p.run(planPrevious(ids: ids, index: 1, position: snap.position), () async {});
      expect(snap.track!.id, 'a');
      expect(seeks, 0);
      p.settle();
    });

    test('previous at the first song restarts it', () async {
      final p = make();
      await p.run(planPrevious(ids: ids, index: 0, position: const Duration(seconds: 1)), () async {});
      expect(seeks, 1);
      expect(writes, isEmpty);
    });

    test('a core error puts the old picture back, and the sound', () async {
      preloaded = t('b');
      final before = snap;
      final p = make();
      await expectLater(
        p.run(planNext(ids: ids, index: 0, repeatAll: false), () async => throw StateError('no stream')),
        throwsStateError,
      );
      expect(snap.track!.id, 'a');
      expect(snap.position, before.position);
      expect(snap.duration, before.duration);
      expect(snap.buffering, before.buffering);
      expect(snap.lastError, 'old problem');
      expect(p.pending, isFalse);
      expect(mutes, [true, false]);
    });

    test('revert keeps a queue update that arrived meanwhile', () async {
      preloaded = t('b');
      final p = make();
      final core = Completer<void>();
      final run = p.run(planNext(ids: ids, index: 0, repeatAll: false), () => core.future);
      snap = snap.copyWith(volume: 0.5); // an unrelated change while waiting
      core.completeError(StateError('x'));
      await expectLater(run, throwsStateError);
      expect(snap.volume, 0.5);
      expect(snap.track!.id, 'a');
    });

    test('two quick presses: the second goes on from the target, the oldest picture is kept', () async {
      cache
        ..put(t('b'))
        ..put(t('c'));
      final p = make();
      final c1 = Completer<void>();
      final r1 = p.run(planNext(ids: ids, index: p.effectiveIndex(0), repeatAll: false), () => c1.future);
      expect(p.effectiveIndex(0), 1);
      final c2 = Completer<void>();
      final r2 = p.run(planNext(ids: ids, index: p.effectiveIndex(0), repeatAll: false), () => c2.future);
      expect(snap.track!.id, 'c');
      c1.complete();
      await r1;
      c2.completeError(StateError('boom'));
      await expectLater(r2, throwsStateError);
      expect(snap.track!.id, 'a', reason: 'back to what was shown before the first press');
    });

    test('settle without a switch does nothing', () {
      final p = make();
      p.settle();
      expect(mutes, isEmpty);
    });

    test('if the core never answers with a song, the old picture comes back', () async {
      preloaded = t('b');
      final p = make(safety: const Duration(milliseconds: 20));
      await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
      expect(snap.track!.id, 'b');
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(snap.track!.id, 'a');
      expect(p.pending, isFalse);
      expect(mutes, [true, false]);
    });


    test('timeout, core already on the target: new song stays, old sound stopped for good', () async {
      preloaded = t('b');
      snap = snap.copyWith(queue: () => queueAt(0));
      final p = make(safety: const Duration(milliseconds: 20));
      await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
      snap = snap.copyWith(queue: () => queueAt(1)); // QueueChanged: the core moved
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(snap.track!.id, 'b');
      expect(stops, 1);
      expect(p.pending, isFalse);
      expect(mutes, [true, false], reason: 'unmuted only after the old song was stopped');
    });

    test('timeout, queue still on the old song: revert and unmute, nothing stopped', () async {
      preloaded = t('b');
      snap = snap.copyWith(queue: () => queueAt(0));
      final p = make(safety: const Duration(milliseconds: 20));
      await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(snap.track!.id, 'a');
      expect(stops, 0);
      expect(mutes, [true, false]);
    });

    test('throw after the core moved: keep the new song, stop the old, still throws', () async {
      preloaded = t('b');
      snap = snap.copyWith(queue: () => queueAt(0));
      final p = make();
      await expectLater(
        p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {
          snap = snap.copyWith(queue: () => queueAt(1));
          throw StateError('waiting for connection');
        }),
        throwsStateError,
      );
      await Future<void>.delayed(Duration.zero);
      expect(snap.track!.id, 'b');
      expect(stops, 1);
      expect(mutes, [true, false]);
    });

    test('throw with the queue still on the old song: revert, nothing stopped', () async {
      preloaded = t('b');
      snap = snap.copyWith(queue: () => queueAt(0));
      final p = make();
      await expectLater(
        p.run(planNext(ids: ids, index: 0, repeatAll: false), () async => throw StateError('x')),
        throwsStateError,
      );
      expect(snap.track!.id, 'a');
      expect(stops, 0);
      expect(mutes, [true, false]);
    });

    group('pause during the wait', () {
      Future<SkipPreview> pendingSkip() async {
        preloaded = t('b');
        final p = make();
        await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
        return p;
      }

      test('pause during the wait: the autoplay the core asked for is overridden', () async {
        final p = await pendingSkip();
        p.notePause();
        expect(p.autoplayFor(true), isFalse);
        p.settle();
      });

      test('pause then play during the wait: autoplays as the core says', () async {
        final p = await pendingSkip();
        p.notePause();
        p.notePlay();
        expect(p.autoplayFor(true), isTrue);
        expect(p.autoplayFor(false), isFalse, reason: 'never plays when the core says no');
        p.settle();
      });

      test('pause with no skip pending has no effect on a later NowPlaying', () async {
        final p = make();
        p.notePause();
        expect(p.autoplayFor(true), isTrue);
        await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
        expect(p.autoplayFor(true), isTrue, reason: 'the old pause is not carried into a later skip');
        p.settle();
      });

      test('the flag is cleared when the skip settles', () async {
        final p = await pendingSkip();
        p.notePause();
        p.settle();
        expect(p.autoplayFor(true), isTrue);
      });

      test('the flag is cleared by a revert', () async {
        preloaded = t('b');
        final p = make();
        await expectLater(
          p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {
            p.notePause();
            throw StateError('x');
          }),
          throwsStateError,
        );
        expect(p.autoplayFor(true), isTrue);
      });
    });

    group('core says the track is changing', () {
      test('same target as our skip: no change', () async {
        preloaded = t('b');
        final p = make();
        await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
        final seen = writes.length;
        p.onCoreChanging(t('b'));
        expect(writes.length, seen);
        expect(mutes, [true]);
        expect(p.targetId, 'b');
        p.settle();
      });

      test('different target while pending: the screen follows the core', () async {
        preloaded = t('b');
        final p = make();
        await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
        expect(snap.track!.id, 'b');
        p.onCoreChanging(t('c', ms: 99000)); // e.g. a repeat-all wrap that went elsewhere
        expect(snap.track!.id, 'c');
        expect(snap.position, Duration.zero);
        expect(snap.duration, const Duration(milliseconds: 99000));
        expect(p.targetId, 'c');
        expect(mutes, [true], reason: 'already muted, not muted twice');
        p.settle();
        expect(mutes, [true, false]);
      });

      test('no skip pending: it becomes pending, shown and muted; NowPlaying settles it', () {
        final p = make();
        expect(p.pending, isFalse);
        p.onCoreChanging(t('b', ms: 150000));
        expect(p.pending, isTrue);
        expect(snap.track!.id, 'b');
        expect(snap.position, Duration.zero);
        expect(snap.buffering, isTrue);
        expect(snap.lastError, isNull);
        expect(mutes, [true]);
        expect(cache.get('b'), isNotNull);
        p.confirm(); // NowPlaying arrives
        p.settle(); // and the song is loaded
        expect(p.pending, isFalse);
        expect(mutes, [true, false]);
      });

      test('pause during that wait wins, like for our own skips', () {
        final p = make();
        p.onCoreChanging(t('b'));
        p.notePause();
        expect(p.autoplayFor(true), isFalse);
        p.settle();
        expect(p.autoplayFor(true), isTrue);
      });

      test('a core-started switch with no NowPlaying ends by itself: new song stays, old stopped', () async {
        final p = SkipPreview(
          read: () => snap,
          write: (s) => snap = s,
          lookup: (_) async => null,
          cache: cache,
          preloadedTrack: () => null,
          silence: mutes.add,
          seekToStart: () async {},
          stopOld: () async => stops++,
          safety: Duration.zero,
        );
        // The built-in wait is safety + 10 s: only check that it is armed and not undone early.
        p.onCoreChanging(t('b'));
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(p.pending, isTrue);
        expect(snap.track!.id, 'b');
        expect(stops, 0);
        p.settle();
      });
    });

    test('a NowPlaying (confirm) stops the safety undo', () async {
      preloaded = t('b');
      final p = make(safety: const Duration(milliseconds: 20));
      await p.run(planNext(ids: ids, index: 0, repeatAll: false), () async {});
      p.confirm();
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(snap.track!.id, 'b');
      expect(p.pending, isTrue, reason: 'still waiting for the sound to load');
      p.settle();
    });
  });
}
