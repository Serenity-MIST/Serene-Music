import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart' show ModeToggle;
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/playing/queue_sheet.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart';

import 'fixtures.dart';

/// Like `app()`, but the test can push new snapshots (track changes).
Widget liveApp(Widget child, FakeBackend fake, StreamController<PlayerSnapshot> snaps, PlayerSnapshot first) => ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(fake),
        sleepClockProvider.overrideWithValue(() => sleepFixtureNow),
        playerSnapshotProvider.overrideWith((ref) async* {
          yield first;
          yield* snaps.stream;
        }),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sereneTheme(),
        home: Scaffold(body: child),
      ),
    );

/// Swipes a row away and lets the dismiss and shrink animations finish (the
/// removal message is then about 1 s old at most).
Future<void> swipeAway(WidgetTester t, String title) async {
  await t.ensureVisible(find.text(title));
  await t.pump();
  await t.drag(find.text(title), const Offset(-500, 0));
  for (var i = 0; i < 5; i++) {
    await t.pump(SereneMotion.medium);
  }
}

/// A queue mode button (shuffle, repeat, sleep) by its label.
Finder toggle(String label) => find.byWidgetPredicate((w) => w is ModeToggle && w.semanticLabel == label);

void main() {
  setUpAll(loadInter);

  testWidgets('after N songs counts track changes and stops on the last one', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    final snaps = StreamController<PlayerSnapshot>.broadcast();
    addTearDown(snaps.close);
    await t.pumpWidget(liveApp(const SleepSheet(), f, snaps, nowPlayingSnap()));
    await t.pump();
    await t.pump();
    await t.tap(find.text('3 songs'));
    await t.pump();
    expect(find.text('Stops after 3 songs · 2 to go'), findsOneWidget);
    expect(f.calls, isEmpty); // nothing running in the core, nothing to cancel

    snaps.add(nowPlayingSnap().copyWith(track: () => saltAir));
    await t.pump();
    await t.pump();
    expect(find.text('Stops after 3 songs · 1 to go'), findsOneWidget);
    expect(f.calls, isEmpty);

    // The same song again (a position tick) does not count.
    snaps.add(nowPlayingSnap(positionSec: 80).copyWith(track: () => saltAir));
    await t.pump();
    expect(find.text('Stops after 3 songs · 1 to go'), findsOneWidget);

    snaps.add(nowPlayingSnap().copyWith(track: () => greenHour));
    await t.pump();
    await t.pump();
    expect(f.calls, ['sleepEnd']);
    expect(find.textContaining('Stops after 3 songs'), findsNothing);
  });

  testWidgets('a minutes timer and turn off both clear the song count', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    final snaps = StreamController<PlayerSnapshot>.broadcast();
    addTearDown(snaps.close);
    await t.pumpWidget(liveApp(const SleepSheet(), f, snaps, nowPlayingSnap()));
    await t.pump();
    await t.pump();
    await t.tap(find.text('2 songs'));
    await t.pump();
    expect(find.text('Stops after 2 songs · 1 to go'), findsOneWidget);
    await t.tap(find.text('30 min'));
    await t.pump();
    expect(find.textContaining('Stops after'), findsNothing);
    expect(f.calls, ['sleep 30']);

    await t.tap(find.text('5 songs'));
    await t.pump();
    expect(find.text('Stops after 5 songs · 4 to go'), findsOneWidget);
    await t.tap(find.text('Turn off'));
    await t.pump();
    expect(find.textContaining('Stops after'), findsNothing);
    expect(f.calls, ['sleep 30', 'sleepCancel']);
  });

  testWidgets('the countdown ticks each second and +5 min restarts with the total', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const SleepSheet(), f, nowPlayingSnap(sleep: const Duration(minutes: 20))));
    await t.pump();
    await t.pump();
    expect(find.text('20:00'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    expect(find.text('19:59'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(find.text('19:57'), findsOneWidget);

    await t.tap(find.text('+5 min'));
    await t.pump();
    expect(f.calls, ['sleep 25']); // 19:57 + 5:00 = 24:57, up to the next minute
    final container = ProviderScope.containerOf(t.element(find.byType(SleepSheet)));
    expect(container.read(sleepPresetProvider), 25);
  });

  testWidgets('+5 min is only offered while a minutes timer runs', (t) async {
    useMockupView(t);
    await t.pumpWidget(app(const SleepSheet(), FakeBackend(), nowPlayingSnap()));
    await t.pump();
    expect(find.text('+5 min'), findsNothing);
  });

  testWidgets('queue buttons: shuffle, repeat cycle and sleep', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    // queueSnap has repeat on "all" and shuffle off.
    expect(toggle('Repeat all'), findsOneWidget);
    await t.tap(toggle('Shuffle'));
    await t.pump();
    await t.tap(toggle('Repeat all'));
    await t.pump();
    expect(f.calls, ['shuffle true', 'repeat RepeatMode.one']);

    await t.tap(toggle('Sleep'));
    await t.pump();
    await t.pump(SereneMotion.long);
    expect(find.text('Sleep timer'), findsOneWidget);
  });

  testWidgets('queue repeat goes off, all, one, off', (t) async {
    useMockupView(t);
    for (final (from, label, to) in [
      (RepeatMode.off, 'Repeat', 'RepeatMode.all'),
      (RepeatMode.one, 'Repeat one', 'RepeatMode.off'),
    ]) {
      final f = FakeBackend();
      final snap = nowPlayingSnap().copyWith(queue: () => qstate(repeat: from));
      await t.pumpWidget(const SizedBox()); // fresh providers for each round
      await t.pumpWidget(app(const QueuePage(), f, snap, scaffold: false));
      await t.pump();
      await t.pump();
      await t.tap(toggle(label));
      await t.pump();
      expect(f.calls, ['repeat $to']);
    }
  });

  testWidgets('swipe hides the row at once, Undo brings it back with no call', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    await swipeAway(t, 'Green Hour');
    expect(find.text('Green Hour'), findsNothing);
    expect(find.text('Removed Green Hour'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(f.calls, isNot(contains('remove q2')));

    await t.tap(find.text('Undo'));
    await t.pump();
    await t.pump(SereneMotion.medium); // the message leaves
    expect(find.text('Green Hour'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    await t.pump(const Duration(seconds: 6));
    expect(f.calls.where((c) => c.startsWith('remove')), isEmpty);
  });

  testWidgets('the removal is only sent when the message times out', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    await swipeAway(t, 'Green Hour');
    await t.pump(const Duration(seconds: 2));
    expect(f.calls, isNot(contains('remove q2')));
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(f.calls, contains('remove q2'));
    await t.pump(const Duration(seconds: 1)); // the message finishes leaving
    expect(find.textContaining('Removed'), findsNothing);
  });

  testWidgets('closing the sheet settles a pending removal', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    await swipeAway(t, 'Green Hour');
    await t.pumpWidget(const SizedBox());
    expect(f.calls, contains('remove q2'));
  });

  testWidgets('Undo still works after the queue was closed', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(Builder(builder: (c) => TextButton(onPressed: () => showQueue(c), child: const Text('open'))), f, queueSnap()));
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await swipeAway(t, 'Green Hour');
    t.state<NavigatorState>(find.byType(Navigator).first).pop();
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(f.calls, contains('remove q2'));
    await t.tap(find.text('Undo'));
    await t.pump();
    expect(f.calls.last, startsWith('putBack ${greenHour.id} '));
    await t.pump(const Duration(seconds: 6));
  });

  testWidgets('tapping a coming song jumps to it', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Green Hour'));
    await t.pump();
    final v = await f.queueView();
    final at = v.upcoming.indexWhere((e) => e.uid == 'q2');
    expect(f.calls, contains('skipTo ${v.state.index + 1 + at}'));
  });

  testWidgets('Save as playlist opens the picker with every queued song, now playing first', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    expect(find.text('Save as playlist'), findsOneWidget);
    await t.tap(find.text('Save as playlist'));
    await t.pump();
    await t.pump(SereneMotion.long);
    // The picker runs; with no core here it answers with its error toast.
    expect(find.textContaining("Couldn't load your playlists"), findsOneWidget);
  });

  group('suggested (smart radio) songs', () {
    QueueView radioView() => QueueView(
          state: qstate(),
          current: entry('q0', driftLine),
          upcoming: [
            entry('q1', saltAir),
            entry('q2', harbourLights, QueueOrigin.radio),
            entry('q3', greenHour),
            entry('q4', windowSeat, QueueOrigin.radio),
            entry('q5', longWayRound, QueueOrigin.radio),
          ],
        );

    Future<FakeBackend> open(WidgetTester t) async {
      useMockupView(t);
      final f = FakeBackend()..view = radioView();
      await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
      await t.pump();
      await t.pump();
      await t.pump(const Duration(seconds: 1)); // the rows finish rising
      return f;
    }

    testWidgets('sit below the rest under a faint header, dimmed', (t) async {
      await open(t);
      expect(find.text('Suggested'), findsOneWidget);
      final head = t.getTopLeft(find.text('Suggested')).dy;
      expect(t.getTopLeft(find.text('Green Hour')).dy, lessThan(head));
      for (final title in ['Harbour Lights', 'Window Seat', 'Long Way Round']) {
        expect(t.getTopLeft(find.text(title)).dy, greaterThan(head));
      }
      expect(find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.6), findsNWidgets(3));
    });

    testWidgets('can still be swiped away', (t) async {
      final f = await open(t);
      await swipeAway(t, 'Window Seat');
      expect(find.text('Removed Window Seat'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      expect(f.calls, contains('remove q4'));
    });

    testWidgets('reorder inside the group uses the real queue index', (t) async {
      final f = await open(t);
      // Handles in order: q1, q3 (the main group), then q2, q4, q5.
      await t.ensureVisible(find.text('Long Way Round')); // the whole group on screen
      await t.pump();
      // Down one row (about 72 dp), in steps so the list sees the drag move.
      final g = await t.startGesture(t.getCenter(find.byType(ReorderableDragStartListener).at(2)));
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(0, 20));
        await t.pump(SereneMotion.fast);
      }
      await g.up();
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(f.calls, ['move q2 4']);
    });
  });
}
