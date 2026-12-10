// The mini player (#143 title swap, play/pause morph, #124 heart, #165 buffering, #87 names).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<void> pump(WidgetTester t, Widget mini, {bool reduced = false}) async {
  t.view.physicalSize = const Size(360, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: reduced), child: SereneFit(child: w!)),
    home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 340, child: mini))),
  ));
}

MiniPlayer mini({String title = 'Low Tide', String artist = 'Ana', bool playing = true, bool buffering = false, bool? liked, ValueChanged<bool>? onLiked, VoidCallback? onPlay}) =>
    MiniPlayer(title: title, artist: artist, cover: SereneCover.lowTide, playing: playing, buffering: buffering, liked: liked, onLikedChanged: onLiked, onPlayPause: onPlay ?? () {}, onTap: () {}, progress: 0.4);

void main() {
  setUp(SereneMarquee.resetForTest);
  tearDown(SereneMarquee.resetForTest);

  testWidgets('play button draws the morphing icon on a 48 dp disc, named Pause / Play', (t) async {
    final h = t.ensureSemantics();
    await pump(t, mini());
    expect(find.byType(SerenePlayPauseIcon), findsOneWidget);
    expect(find.byType(PlayDisc), findsNothing);
    expect(find.bySemanticsLabel('Pause'), findsOneWidget);
    final disc = find.ancestor(of: find.byType(SerenePlayPauseIcon), matching: find.byType(Container)).first;
    expect(t.getRect(disc).width, closeTo(48, 0.6)); // real dp on the 360 dp phone
    final touch = t.getRect(find.ancestor(of: find.byType(SerenePlayPauseIcon), matching: find.byType(SereneTouchExtent)).first);
    expect(touch.width, greaterThanOrEqualTo(48 - 0.01));
    expect(touch.height, greaterThanOrEqualTo(48 - 0.01));
    await pump(t, mini(playing: false));
    expect(find.bySemanticsLabel('Play'), findsOneWidget);
    h.dispose();
  });

  testWidgets('play button works', (t) async {
    var n = 0;
    await pump(t, mini(onPlay: () => n++));
    await t.tap(find.byType(SerenePlayPauseIcon));
    expect(n, 1);
  });

  testWidgets('a new title swaps in with an AnimatedSwitcher and the old one leaves', (t) async {
    await pump(t, mini(title: 'Song A'));
    expect(find.text('Song A'), findsOneWidget);
    await pump(t, mini(title: 'Song B'));
    await t.pump(const Duration(milliseconds: 60));
    expect(find.text('Song A'), findsOneWidget, reason: 'still fading out');
    expect(find.text('Song B'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Song A'), findsNothing);
    expect(find.text('Song B'), findsOneWidget);
  });

  testWidgets('with reduced motion the title just changes', (t) async {
    await pump(t, mini(title: 'Song A'), reduced: true);
    await pump(t, mini(title: 'Song B'), reduced: true);
    await t.pump();
    await t.pump();
    expect(find.text('Song A'), findsNothing);
  });

  testWidgets('the title is a marquee', (t) async {
    await pump(t, mini());
    expect(find.byType(SereneMarquee), findsOneWidget);
  });

  group('heart (#124)', () {
    testWidgets('no handler: no heart', (t) async {
      await pump(t, mini());
      expect(find.byType(SereneHeartButton), findsNothing);
    });

    testWidgets('with a handler: a 48 dp heart before the play button, named, and it calls back', (t) async {
      final h = t.ensureSemantics();
      bool? got;
      await pump(t, mini(liked: false, onLiked: (v) => got = v));
      final heart = find.byType(SereneHeartButton);
      expect(heart, findsOneWidget);
      expect(t.getRect(heart).width, greaterThanOrEqualTo(48 - 0.01));
      expect(t.getRect(heart).height, greaterThanOrEqualTo(48 - 0.01));
      expect(t.getTopLeft(heart).dx, lessThan(t.getTopLeft(find.byType(SerenePlayPauseIcon)).dx));
      expect(find.bySemanticsLabel('Like'), findsOneWidget);
      await t.tap(heart);
      expect(got, isTrue);
      h.dispose();
    });

    testWidgets('liked shows Unlike, and the title still gets room', (t) async {
      final h = t.ensureSemantics();
      await pump(t, mini(liked: true, onLiked: (_) {}));
      expect(find.bySemanticsLabel('Unlike'), findsOneWidget);
      expect(t.getSize(find.byType(SereneMarquee)).width, greaterThan(80));
      h.dispose();
    });
  });

  group('buffering (#165)', () {
    testWidgets('a highlight travels the ring while buffering and stops after', (t) async {
      await pump(t, mini(buffering: true));
      expect(find.byKey(const Key('miniRingHighlight')), findsOneWidget);
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
      await pump(t, mini(buffering: false));
      expect(find.byKey(const Key('miniRingHighlight')), findsNothing);
      // No ticker left running: the tree settles.
      await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
    });

    testWidgets('reduced motion: a static dimmed ring and nothing moving', (t) async {
      await pump(t, mini(buffering: true), reduced: true);
      expect(find.byKey(const Key('miniRingDimmed')), findsOneWidget);
      expect(find.byKey(const Key('miniRingHighlight')), findsNothing);
    });

    testWidgets('not buffering: nothing extra', (t) async {
      await pump(t, mini());
      expect(find.byKey(const Key('miniRingDimmed')), findsNothing);
      expect(find.byKey(const Key('miniRingHighlight')), findsNothing);
    });
  });

  group('paused marquee', () {
    const long = 'A very long song title that will never ever fit in the mini player';

    testWidgets('a paused mini player with a long title settles', (t) async {
      await pump(t, mini(title: long, playing: false));
      await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
      expect(t.binding.hasScheduledFrame, isFalse);
      expect(SereneMarquee.scrollingCount, 0);
    });

    testWidgets('a playing one scrolls after the wait, and pausing stops it', (t) async {
      await pump(t, mini(title: long));
      await t.pump(const Duration(milliseconds: 1900));
      expect(SereneMarquee.scrollingCount, 1);
      await pump(t, mini(title: long, playing: false));
      await t.pumpAndSettle(const Duration(milliseconds: 100), EnginePhase.sendSemanticsUpdate, const Duration(seconds: 5));
      expect(SereneMarquee.scrollingCount, 0);
    });
  });
}
