// #36: the mini player's breathing glow runs only when glow && playing && !reduced,
// with one ticker, in its own repaint boundary, without rebuilding the content.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Widget _wrap({required bool glow, required bool playing, bool reduced = false}) => MaterialApp(
      theme: sereneTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: MiniPlayer(title: 'Moon River', artist: 'Someone', cover: SereneCover.lantern, glow: glow, playing: playing),
            ),
          ),
        ),
      ),
    );

Finder get _glowBoundary => find.descendant(of: find.byType(MiniPlayer), matching: find.byType(RepaintBoundary));

void main() {
  test('the rule: glow && playing && !reduced', () {
    for (final glow in [false, true]) {
      for (final playing in [false, true]) {
        for (final reduced in [false, true]) {
          expect(miniGlowRuns(glow: glow, playing: playing, reduced: reduced), glow && playing && !reduced);
        }
      }
    }
  });

  testWidgets('glow off (the default): no glow layer, no ticker', (t) async {
    await t.pumpWidget(_wrap(glow: false, playing: true));
    await t.pump(const Duration(seconds: 2));
    expect(t.binding.transientCallbackCount, 0);
  });

  testWidgets('glow on and playing: one ticker runs, in its own repaint boundary', (t) async {
    await t.pumpWidget(_wrap(glow: false, playing: true));
    final boundariesOff = _glowBoundary.evaluate().length;
    await t.pumpWidget(_wrap(glow: true, playing: true));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.transientCallbackCount, 1, reason: 'a single ticker');
    expect(_glowBoundary.evaluate().length, boundariesOff + 1);
  });

  testWidgets('paints the blur again only when its shade changed', (t) async {
    await t.pumpWidget(_wrap(glow: true, playing: true));
    await t.pump(const Duration(seconds: 2));
    final glow = t.renderObject(find.descendant(of: _glowBoundary.first, matching: find.byType(CustomPaint)).first);
    var paints = 0;
    for (var i = 0; i < 270; i++) {
      await t.pump(const Duration(microseconds: 16667), EnginePhase.build);
      if (glow.debugNeedsPaint) paints++;
      await t.pump();
    }
    // One breath is 270 frames and about 100 shades up and down.
    expect(paints, inInclusiveRange(60, 120));
  });

  testWidgets('keeps running after many frames, still one ticker', (t) async {
    await t.pumpWidget(_wrap(glow: true, playing: true));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(t.binding.transientCallbackCount, 1);
  });

  testWidgets('the mini player content is not rebuilt per frame', (t) async {
    await t.pumpWidget(_wrap(glow: true, playing: true));
    final before = t.widget(find.text('Moon River'));
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(identical(t.widget(find.text('Moon River')), before), isTrue);
  });

  testWidgets('paused: eases to still over about 1.2 s, then the ticker stops', (t) async {
    await t.pumpWidget(_wrap(glow: true, playing: true));
    await t.pump(const Duration(seconds: 3));
    expect(t.binding.transientCallbackCount, 1);
    await t.pumpWidget(_wrap(glow: true, playing: false));
    // The play disc's own icon morph is done after 600 ms; the glow is still easing.
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 900));
    expect(t.binding.transientCallbackCount, 1, reason: 'still easing at 1.0 s');
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 50));
    expect(t.binding.transientCallbackCount, 0, reason: 'still after about 1.2 s');
  });

  testWidgets('resumes when playing again', (t) async {
    await t.pumpWidget(_wrap(glow: true, playing: false));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.transientCallbackCount, 0);
    await t.pumpWidget(_wrap(glow: true, playing: true));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.transientCallbackCount, 1);
  });

  testWidgets('reduced motion: off, no ticker, no glow layer', (t) async {
    await t.pumpWidget(_wrap(glow: false, playing: true, reduced: true));
    final boundariesOff = _glowBoundary.evaluate().length;
    await t.pumpWidget(_wrap(glow: true, playing: true, reduced: true));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.transientCallbackCount, 0);
    expect(_glowBoundary.evaluate().length, boundariesOff);
  });

  testWidgets('turning reduced motion on mid-play stops it', (t) async {
    await t.pumpWidget(_wrap(glow: true, playing: true));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.transientCallbackCount, 1);
    await t.pumpWidget(_wrap(glow: true, playing: true, reduced: true));
    await t.pump(const Duration(seconds: 1));
    expect(t.binding.transientCallbackCount, 0);
  });
}
