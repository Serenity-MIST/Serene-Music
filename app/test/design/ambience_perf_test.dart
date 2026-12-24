import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Widget _host(Widget child, {bool reduced = false, bool tickers = true}) => MediaQuery(
      data: MediaQueryData(size: const Size(400, 800), disableAnimations: reduced),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: TickerMode(enabled: tickers, child: SizedBox(width: 400, height: 800, child: child)),
      ),
    );

SereneAmbienceState _state(WidgetTester t) => t.state<SereneAmbienceState>(find.byType(SereneAmbience));

/// Counts how often it paints.
class _CountPainter extends CustomPainter {
  _CountPainter(this.counter);
  final List<int> counter;
  @override
  void paint(Canvas canvas, Size size) => counter[0]++;
  @override
  bool shouldRepaint(_CountPainter old) => false;
}

void main() {
  testWidgets('playing false: one still frame, no scheduled frames', (t) async {
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback, playing: false)));
    await t.pumpAndSettle();
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(_state(t).ticking, isFalse);
    expect(_state(t).gradientCount, 1);
  });

  testWidgets('reduced motion: no ticker, no frames', (t) async {
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback), reduced: true));
    await t.pumpAndSettle();
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(_state(t).ticking, isFalse);
  });

  testWidgets('TickerMode off: no frames; back on, it moves again', (t) async {
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback), tickers: false));
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(seconds: 2));
    expect(t.binding.hasScheduledFrame, isFalse);
    expect(_state(t).motion, 0);
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback)));
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(seconds: 2));
    expect(_state(t).motion, 1);
  });

  testWidgets('app not resumed: ticker stops; resumed: it restarts', (t) async {
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback)));
    await t.pump(const Duration(milliseconds: 16));
    expect(_state(t).ticking, isTrue);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    expect(_state(t).ticking, isFalse);
    expect(t.binding.hasScheduledFrame, isFalse);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(_state(t).ticking, isTrue);
  });

  testWidgets('playing true: it advances, and the gradients are made once', (t) async {
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback, bpm: 60)));
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(seconds: 2));
    final p1 = _state(t).pulse;
    final seen = <double>{p1};
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 50));
      seen.add(_state(t).pulse);
    }
    expect(seen.length, greaterThan(5));
    expect(t.binding.hasScheduledFrame, isTrue);
    expect(_state(t).gradientCount, 1, reason: 'not made again while only animating');
  });

  testWidgets('new colours make them again; a stable frame does not', (t) async {
    const other = SereneCoverColors(tint: Color(0xFF223344), accent: Color(0xFFAA5533), accent2: Color(0xFF55AA33));
    await t.pumpWidget(_host(const SereneAmbience(colors: SereneCoverColors.fallback, playing: false)));
    await t.pumpAndSettle();
    expect(_state(t).gradientCount, 1);
    await t.pumpWidget(_host(const SereneAmbience(colors: other, playing: false)));
    await t.pumpAndSettle();
    expect(_state(t).gradientCount, greaterThan(1));
    final n = _state(t).gradientCount;
    await t.pump(const Duration(seconds: 1));
    expect(_state(t).gradientCount, n);
    expect(t.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('the child does not repaint on ambience ticks', (t) async {
    final count = [0];
    await t.pumpWidget(_host(SereneAmbience(
      colors: SereneCoverColors.fallback,
      child: CustomPaint(painter: _CountPainter(count), child: const SizedBox.expand()),
    )));
    await t.pump(const Duration(milliseconds: 16));
    final before = count[0];
    final s = _state(t);
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(s.ticking, isTrue);
    expect(count[0], before, reason: 'child painted ${count[0] - before} extra times');
  });

  testWidgets('the ambience does not repaint when the child does', (t) async {
    final tick = ValueNotifier(0);
    addTearDown(tick.dispose);
    await t.pumpWidget(_host(SereneAmbience(
      colors: SereneCoverColors.fallback,
      playing: false,
      child: CustomPaint(painter: _Repainting(tick), child: const SizedBox.expand()),
    )));
    await t.pumpAndSettle();
    final boundary = t.renderObject<RenderRepaintBoundary>(find.descendant(of: find.byType(SereneAmbience), matching: find.byType(RepaintBoundary)).first);
    expect(boundary.debugNeedsPaint, isFalse);
    tick.value++;
    await t.pump();
    expect(boundary.debugNeedsPaint, isFalse);
  });
}

class _Repainting extends CustomPainter {
  _Repainting(this.l) : super(repaint: l);
  final Listenable l;
  @override
  void paint(Canvas canvas, Size size) {}
  @override
  bool shouldRepaint(_Repainting old) => false;
}
