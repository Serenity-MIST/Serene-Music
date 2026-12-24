import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/icons.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart';

import 'fixtures.dart';

PlayerSnapshot _snap({int sec = 10, bool playing = true}) =>
    PlayerSnapshot(track: driftLine, position: Duration(seconds: sec), duration: const Duration(seconds: 100), playing: playing);

Widget _host(Widget child) => MaterialApp(theme: sereneTheme(), home: Scaffold(body: Center(child: child)));

void main() {
  setUpAll(loadInter);

  testWidgets('the ring moves every frame between player updates, up to 1.5 s', (t) async {
    final key = GlobalKey<SmoothRingState>();
    await t.pumpWidget(_host(SizedBox.square(dimension: 300, child: SmoothRing(key: key, snapshot: _snap(), radius: 140, stroke: 10))));
    expect(key.currentState!.shownProgress, closeTo(0.10, 1e-6));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(key.currentState!.shownProgress, closeTo(0.105, 0.002));
    await t.pump(const Duration(seconds: 5)); // the player went quiet: stops at +1.5 s
    expect(key.currentState!.shownProgress, closeTo(0.115, 0.002));
  });

  testWidgets('the ring holds still while paused', (t) async {
    final key = GlobalKey<SmoothRingState>();
    await t.pumpWidget(_host(SizedBox.square(dimension: 300, child: SmoothRing(key: key, snapshot: _snap(playing: false), radius: 140, stroke: 10))));
    await t.pump(const Duration(seconds: 1));
    expect(key.currentState!.shownProgress, closeTo(0.10, 1e-6));
  });

  testWidgets('the ring paints only when it moved, not on every frame', (t) async {
    final snap = PlayerSnapshot(track: driftLine, position: const Duration(seconds: 10), duration: const Duration(minutes: 4), playing: true);
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host(SizedBox.square(dimension: 300, child: SmoothRing(snapshot: snap, radius: 140, stroke: 10))));
    await t.pump();
    final ring = t.renderObject(find.descendant(of: find.byType(SmoothRing), matching: find.byType(CustomPaint)));
    var paints = 0;
    for (var i = 0; i < 60; i++) {
      await t.pump(const Duration(milliseconds: 16), EnginePhase.build);
      if (ring.debugNeedsPaint) paints++;
      await t.pump();
    }
    expect(paints, inInclusiveRange(5, 25));
  });

  testWidgets('with remove animations on, a playing song keeps no frames going', (t) async {
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: Column(children: [
          SizedBox.square(dimension: 300, child: SmoothRing(snapshot: _snap(), radius: 140, stroke: 10)),
          const NowPlayingBars(),
        ]),
      ),
    ));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the ring thickens 10 to 18 while dragged and settles back', (t) async {
    final key = GlobalKey<SmoothRingState>();
    final drag = ValueNotifier(false);
    await t.pumpWidget(_host(SizedBox.square(dimension: 300, child: SmoothRing(key: key, snapshot: _snap(playing: false), radius: 140, stroke: 10, drag: drag))));
    expect(key.currentState!.shownStroke, 10);
    drag.value = true;
    await t.pump();
    await t.pump(SereneMotion.short + const Duration(milliseconds: 50));
    expect(key.currentState!.shownStroke, closeTo(18, 1e-6));
    drag.value = false;
    await t.pump();
    await t.pump(SereneMotion.short);
    expect(key.currentState!.shownStroke, closeTo(10, 1e-6));
  });

  testWidgets('with remove animations on, the stroke changes at once', (t) async {
    final key = GlobalKey<SmoothRingState>();
    final drag = ValueNotifier(false);
    await t.pumpWidget(MaterialApp(
      home: MediaQuery(
        data: const MediaQueryData(disableAnimations: true),
        child: SizedBox.square(dimension: 300, child: SmoothRing(key: key, snapshot: _snap(playing: false), radius: 140, stroke: 10, drag: drag)),
      ),
    ));
    drag.value = true;
    await t.pump();
    await t.pump(const Duration(milliseconds: 16));
    expect(key.currentState!.shownStroke, closeTo(18, 1e-6));
  });

  group('ModeToggle', () {
    final haptics = <String>[];
    setUp(() {
      SereneHaptics.resetForTest();
      haptics.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
        if (c.method == 'HapticFeedback.vibrate') haptics.add(c.arguments as String);
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));

    testWidgets('off, on, badge, tap and a big enough target', (t) async {
      var taps = 0;
      Widget w({required bool on, String? badge}) => _host(ModeToggle(icon: PIcons.repeat, on: on, inside: badge, insideNumber: true, semanticLabel: 'Repeat', onTap: () => taps++));
      await t.pumpWidget(w(on: false, badge: '1'));
      await t.pump(SereneMotion.short);
      expect(t.getSize(find.byType(ModeToggle)).shortestSide, greaterThanOrEqualTo(48 / SereneFit.scaleOf(t.element(find.byType(ModeToggle)))));
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale).first).scale, 0);
      await t.tap(find.byType(ModeToggle));
      await t.pump();
      expect(taps, 1);
      expect(haptics, ['HapticFeedbackType.lightImpact']); // toggle
      await t.pumpWidget(w(on: true, badge: '1'));
      await t.pump(SereneMotion.short);
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale).first).scale, 1);
      expect(find.text('1'), findsOneWidget);
      expect(find.bySemanticsLabel('Repeat'), findsWidgets);
      // A change from outside does not vibrate.
      expect(haptics.length, 1);
    });
  });

  testWidgets('Calm has the design ambience at the back', (t) async {
    useMockupView(t);
    await t.pumpWidget(app(const CalmModePage(animate: false), FakeBackend(), nowPlayingSnap(positionSec: 30), scaffold: false));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(SereneAmbience), findsOneWidget);
    final amb = t.widget<SereneAmbience>(find.byType(SereneAmbience));
    expect(amb.style, SereneAmbienceStyle.calm);
    expect(amb.playing, isTrue);
  });
}
