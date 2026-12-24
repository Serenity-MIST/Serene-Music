import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Widget _host(Widget child, {bool disableAnimations = false}) => MediaQuery(
      data: MediaQueryData(size: const Size(400, 800), disableAnimations: disableAnimations),
      child: Directionality(textDirection: TextDirection.ltr, child: SizedBox(width: 400, height: 800, child: child)),
    );

SereneAmbienceState _state(WidgetTester t) => t.state<SereneAmbienceState>(find.byType(SereneAmbience));

/// Largest pulse seen while pumping [total] in 16 ms frames.
Future<(double, double)> _pulseRange(WidgetTester t, Duration total) async {
  var lo = 2.0, hi = -1.0;
  for (var e = Duration.zero; e < total; e += const Duration(milliseconds: 16)) {
    await t.pump(const Duration(milliseconds: 16));
    final p = _state(t).pulse;
    if (p < lo) lo = p;
    if (p > hi) hi = p;
  }
  return (lo, hi);
}

/// Time between two upward beat attacks, in seconds.
Future<double> _period(WidgetTester t) async {
  final ups = <double>[];
  var prev = _state(t).phase;
  var now = 0.0;
  for (var i = 0; i < 700; i++) {
    await t.pump(const Duration(milliseconds: 16));
    now += 0.016;
    final p = _state(t).phase;
    if (p < prev) ups.add(now);
    prev = p;
  }
  return ups[ups.length - 1] - ups[ups.length - 2];
}

void main() {
  testWidgets('the gradients are drawn at the size of the screen, without stripes', (t) async {
    t.view.physicalSize = const Size(1080, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final key = GlobalKey();
    const green = SereneCoverColors(tint: Color(0xFF1E4A24), accent: Color(0xFF3F9A48), accent2: Color(0xFF2E6E36));
    await t.pumpWidget(Directionality(
      textDirection: TextDirection.ltr,
      child: RepaintBoundary(
        key: key,
        child: const ColoredBox(color: SereneColors.ground, child: SereneAmbience(colors: green, playing: false)),
      ),
    ));
    final data = await t.runAsync(() async {
      final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
      return img.toByteData(format: ui.ImageByteFormat.rawRgba);
    });
    // Dithering changes nearly every pixel. A small picture stretched over the screen
    // makes blocks of equal pixels instead (about one change in five), seen as stripes.
    var changes = 0, all = 0;
    for (var y = 1000; y < 1500; y += 7) {
      for (var x = 1; x < 1080; x++) {
        final i = (y * 1080 + x) * 4;
        if (data!.getUint32(i) != data.getUint32(i - 4)) changes++;
        all++;
      }
    }
    expect(changes / all, greaterThan(0.5));
  });

  for (final style in SereneAmbienceStyle.values) {
    testWidgets('builds and paints in $style', (t) async {
      await t.pumpWidget(_host(SereneAmbience(colors: SereneCoverColors.fallback, style: style, child: const Text('hi'))));
      await t.pump(const Duration(seconds: 2));
      expect(find.text('hi'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
      expect(tester(t), isNull);
      await t.pumpWidget(const SizedBox());
    });
  }

  testWidgets('pulse eases up quickly and falls away slowly', (t) async {
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback, bpm: 60)));
    await t.pump();
    final (lo, hi) = await _pulseRange(t, const Duration(seconds: 3));
    expect(hi, greaterThan(0.95));
    expect(lo, lessThan(0.1));
  });

  testWidgets('when paused the motion settles to still over about 1.2 s', (t) async {
    final playing = ValueNotifier(true);
    addTearDown(playing.dispose);
    await t.pumpWidget(_host(ValueListenableBuilder<bool>(
      valueListenable: playing,
      builder: (_, p, _) => SereneAmbience(colors: SereneCoverColors.fallback, playing: p),
    )));
    await t.pump(const Duration(milliseconds: 16)); // first tick sets the clock
    await t.pump(const Duration(seconds: 2));
    expect(_state(t).motion, 1);
    playing.value = false;
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    final mid = _state(t).motion;
    expect(mid, inInclusiveRange(0.2, 0.8)); // easing, not snapping
    await t.pump(const Duration(milliseconds: 700));
    expect(_state(t).motion, 0);
    await t.pump(const Duration(milliseconds: 50));
    expect(_state(t).ticking, isFalse);
    expect(t.binding.hasScheduledFrame, isFalse);
    // And back up on play.
    playing.value = true;
    await t.pump();
    await t.pump(const Duration(milliseconds: 16)); // first tick sets the clock
    await t.pump(const Duration(milliseconds: 600));
    expect(_state(t).motion, inInclusiveRange(0.2, 0.8));
    await t.pump(const Duration(seconds: 1));
    expect(_state(t).motion, 1);
  });

  testWidgets('a changing bpm changes the pulse period', (t) async {
    final bpm = ValueNotifier<int?>(60);
    addTearDown(bpm.dispose);
    await t.pumpWidget(_host(ValueListenableBuilder<int?>(
      valueListenable: bpm,
      builder: (_, b, _) => SereneAmbience(colors: SereneCoverColors.fallback, bpm: b),
    )));
    await t.pump(const Duration(seconds: 2)); // let motion reach full
    final slow = await _period(t);
    bpm.value = 120;
    await t.pump();
    final fast = await _period(t);
    expect(slow, closeTo(1.0, 0.05));
    expect(fast, closeTo(0.5, 0.05));
    bpm.value = null; // calm default of 72
    await t.pump();
    expect(await _period(t), closeTo(60 / 72, 0.05));
  });

  testWidgets('the beat stays in phase with the position', (t) async {
    final pos = ValueNotifier(const Duration(seconds: 10));
    addTearDown(pos.dispose);
    await t.pumpWidget(_host(SereneAmbience(colors: SereneCoverColors.fallback, bpm: 60, position: pos)));
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 16));
    expect(_state(t).phase, closeTo(0.03, 0.05)); // 10 s at 60 bpm is the start of a beat
    pos.value = const Duration(milliseconds: 10500);
    await t.pump(const Duration(milliseconds: 16));
    expect(_state(t).phase, closeTo(0.5, 0.05));
  });

  testWidgets('with disableAnimations the ticker does not run', (t) async {
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback), disableAnimations: true));
    await t.pump();
    expect(_state(t).ticking, isFalse);
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(_state(t).motion, 0);
    // A new cover just swaps, still without a ticker.
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors(tint: Color(0xFF203040), accent: Color(0xFFAA5544), accent2: Color(0xFFEECC88))), disableAnimations: true));
    await t.pump();
    expect(_state(t).ticking, isFalse);
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('with level given the pulse follows it, smoothed', (t) async {
    final level = ValueNotifier(0.0);
    addTearDown(level.dispose);
    await t.pumpWidget(_host(SereneAmbience(colors: SereneCoverColors.fallback, level: level)));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(_state(t).pulse, lessThan(0.01));
    level.value = 0.8;
    await t.pump(const Duration(milliseconds: 16));
    final first = _state(t).pulse;
    expect(first, inExclusiveRange(0.0, 0.8)); // smoothed, not a jump
    await t.pump(const Duration(seconds: 1));
    expect(_state(t).pulse, closeTo(0.8, 0.02));
    level.value = 0.1;
    await t.pump(const Duration(milliseconds: 200));
    expect(_state(t).pulse, greaterThan(0.3)); // releases slowly
    await t.pump(const Duration(seconds: 2));
    expect(_state(t).pulse, closeTo(0.1, 0.03));
  });

  testWidgets('a new cover crossfades over about 800 ms then the ticker rests when paused', (t) async {
    const a = SereneCoverColors.fallback;
    const b = SereneCoverColors(tint: Color(0xFF203040), accent: Color(0xFFAA5544), accent2: Color(0xFFEECC88));
    await t.pumpWidget(_host(const SereneAmbience(colors: a, playing: false)));
    await t.pump();
    expect(_state(t).ticking, isFalse);
    await t.pumpWidget(_host(const SereneAmbience(colors: b, playing: false)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(_state(t).ticking, isTrue);
    await t.pump(const Duration(milliseconds: 900));
    await t.pump(const Duration(milliseconds: 50));
    expect(_state(t).ticking, isFalse);
  });
}

Object? tester(WidgetTester t) => t.takeException();
