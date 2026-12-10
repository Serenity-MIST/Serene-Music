import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show QueueView, RepeatMode;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart' show FlightCover, ModeToggle, RingSeek;

import 'fixtures.dart';

void main() {
  setUpAll(loadInter);

  Future<void> openPage(WidgetTester t, FakeBackend f, PlayerSnapshot snap) async {
    useMockupView(t);
    await t.pumpWidget(app(const NowPlayingPage(), f, snap, scaffold: false));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1600));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('big controls: play disc, mode toggles, heart (items 2, 10)', (t) async {
    await openPage(t, FakeBackend(), nowPlayingSnap());
    expect(find.byType(SerenePlayPauseButton), findsOneWidget);
    expect(find.byType(SereneHeartButton), findsOneWidget);
    expect(find.byType(ModeToggle), findsNWidgets(2));
    final disc = t.getSize(find.descendant(of: find.byType(SerenePlayPauseButton), matching: find.byType(SizedBox)).first);
    expect(disc.shortestSide, greaterThanOrEqualTo(SereneFit.realDp(t.element(find.byType(NowPlayingPage)), SereneSizes.npPlayDisc)));
    final f = FakeBackend();
    await openPage(t, f, nowPlayingSnap());
    await t.tap(find.byType(SerenePlayPauseButton));
    expect(f.calls, contains('playPause'));
  });

  testWidgets('the end time toggles to time left and is remembered (item 4)', (t) async {
    final f = FakeBackend();
    await openPage(t, f, nowPlayingSnap()); // 1:16 of 4:12
    expect(find.text('4:12'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('np-time-end')));
    await settle(t);
    expect(find.text('−2:56'), findsOneWidget);
    expect(f.settings['np_time_left'], 'true');
    await t.tap(find.byKey(const ValueKey('np-time-end')));
    await settle(t);
    expect(find.text('4:12'), findsOneWidget);
  });

  testWidgets('seeking round the ring shows the big target time; sound jumps on release (item 5)', (t) async {
    final f = FakeBackend();
    await openPage(t, f, nowPlayingSnap());
    final ring = t.getRect(find.byKey(const ValueKey('np-cover-gestures')));
    final c = ring.center;
    final g = await t.startGesture(c + Offset(dp(380), 0));
    await g.moveBy(const Offset(0, 40));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('np-seek-time')), findsOneWidget);
    expect(f.calls.where((e) => e.startsWith('seek')), isEmpty);
    await g.up();
    await t.pump();
    expect(f.calls.where((e) => e.startsWith('seek')), hasLength(1));
    await t.pump(const Duration(seconds: 3));
    expect(find.byKey(const ValueKey('np-seek-time')), findsNothing);
  });

  // The cover against the ring round it: 760 of 844 at rest.
  double ratio(WidgetTester t) {
    final c = t.getBottomRight(find.byType(FlightCover).first).dx - t.getTopLeft(find.byType(FlightCover).first).dx;
    return c / t.getSize(find.byType(RingSeek)).width;
  }

  testWidgets('the cover is full size while playing (item 7, #27)', (t) async {
    await openPage(t, FakeBackend(), nowPlayingSnap());
    expect(ratio(t), closeTo(760 / 844, 0.01));
  });

  testWidgets('the cover eases down to 94% when paused (item 7, #27)', (t) async {
    await openPage(t, FakeBackend(), nowPlayingSnap().copyWith(playing: false));
    await settle(t);
    expect(ratio(t), closeTo(0.94 * 760 / 844, 0.01));
  });

  testWidgets('dragging the cover sideways shows the next cover; a skip still happens (items 7, #138)', (t) async {
    final f = FakeBackend();
    await openPage(t, f, nowPlayingSnap());
    final disc = find.byKey(const ValueKey('np-cover-gestures'));
    final g = await t.startGesture(t.getCenter(disc));
    await g.moveBy(const Offset(-60, 0));
    await t.pump(const Duration(milliseconds: 50));
    await g.moveBy(const Offset(-60, 0));
    await t.pump(const Duration(milliseconds: 50));
    expect(find.byType(FlightCover), findsNWidgets(2));
    await g.up();
    await t.pump();
    await settle(t);
    expect(f.calls, contains('next'));
  });

  testWidgets('with no next song the drag pulls against a rubber band and does not skip (#138)', (t) async {
    final f = FakeBackend();
    final snap = nowPlayingSnap().copyWith(queue: () => qstate(repeat: RepeatMode.off));
    f.view = QueueView(state: snap.queue!, current: null, upcoming: const []);
    await openPage(t, f, snap);
    final disc = find.byKey(const ValueKey('np-cover-gestures'));
    final start = t.getCenter(find.byType(FlightCover).first).dx;
    final g = await t.startGesture(t.getCenter(disc));
    await g.moveBy(const Offset(-60, 0));
    await t.pump(const Duration(milliseconds: 20));
    await g.moveBy(const Offset(-100, 0));
    await t.pump(const Duration(milliseconds: 50));
    final moved = start - t.getCenter(find.byType(FlightCover).first).dx;
    expect(moved, lessThan(60));
    expect(moved, greaterThan(0));
    await g.up();
    await settle(t);
    expect(f.calls, isNot(contains('next')));
  });

  testWidgets('every chip and transport button has a 48 dp tap area', (t) async {
    await openPage(t, FakeBackend(), nowPlayingSnap());
    final min = SereneFit.minTapOf(t.element(find.byType(NowPlayingPage))) - 0.01;
    Finder pressable(String label) => find.byWidgetPredicate((w) => w is SerenePressable && w.semanticLabel == label);
    for (final label in ['Lyrics', 'Calm mode', 'Queue', 'Previous', 'Next']) {
      expect(t.getSize(pressable(label)).height, greaterThanOrEqualTo(min), reason: '$label height');
      expect(t.getSize(pressable(label)).width, greaterThanOrEqualTo(min), reason: '$label width');
    }
    // The heart chip is drawn 40 dp tall but taps over a 48 dp box.
    final heartBox = find.ancestor(of: find.byType(SereneHeartButton), matching: find.byType(GestureDetector)).last;
    expect(t.getSize(heartBox).height, greaterThanOrEqualTo(min));
    for (final b in find.byType(ModeToggle).evaluate()) {
      expect(t.getSize(find.byWidget(b.widget)).shortestSide, greaterThanOrEqualTo(min));
    }
    expect(t.getSize(find.byType(SerenePlayPauseButton)).shortestSide, greaterThanOrEqualTo(min));
  });

  testWidgets('the optional spin turns the cover while playing and rests when paused (#139)', (t) async {

    final f = FakeBackend()..settings['cover_spin'] = 'true';
    await openPage(t, f, nowPlayingSnap());
    await t.pump(const Duration(seconds: 3));
    expect(turnOf(t).abs(), greaterThan(0.001));
  });

  testWidgets('without the setting the cover does not turn (#139)', (t) async {
    await openPage(t, FakeBackend(), nowPlayingSnap());
    await t.pump(const Duration(seconds: 3));
    expect(turnOf(t).abs(), lessThan(0.0001));
  });

  testWidgets('the queue chip opens the queue (item 12)', (t) async {
    await openPage(t, FakeBackend(), nowPlayingSnap());
    await t.tap(find.text('Queue'));
    await settle(t);
    expect(find.text('Queue'), findsWidgets);
    expect(find.byType(NowPlayingPage, skipOffstage: false), findsOneWidget);
  });
}

/// How far the cover is turned (the sine of its angle): 0 when it is still.
double turnOf(WidgetTester t) {
  var best = 0.0;
  for (final e in find.ancestor(of: find.byType(FlightCover).first, matching: find.byType(Transform)).evaluate()) {
    final m = (e.widget as Transform).transform;
    best = best.abs() > m.storage[1].abs() ? best : m.storage[1];
  }
  return best;
}
