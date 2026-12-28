// A film shows its drawings one after another and stays on the last.
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/design/theme/effects.dart';

import '../../core/themes/theme_files.dart';

const _colours = [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF)];

void main() {
  tearDown(() => ThemeEffects.instance
    ..clear()
    ..side = null
    ..films = const {});

  test('effects that come out late draw less, and more again once they are smooth', () {
    final fx = ThemeEffects.instance;
    addTearDown(() => fx.room = 1);
    fx.measured(frames: 60, late: 28);
    expect(fx.room, 0.7);
    fx.measured(frames: 60, late: 20);
    expect(fx.room, 0.45);
    for (var i = 0; i < 16; i++) {
      fx.measured(frames: 60, late: 0);
    }
    expect(fx.room, 1);
    fx.measured(frames: 4, late: 4);
    expect(fx.room, 1, reason: 'too short to tell');
  });

  for (final (play, want) in [(null, [0, 1, 2, 2]), ([2, 0], [2, 0, 0, 0])]) {
    testWidgets('drawings follow each other ${play ?? 'in order'}', (t) async {
      final rec = ui.PictureRecorder(), c = Canvas(rec);
      for (final (i, colour) in _colours.indexed) {
        c.drawRect(Rect.fromLTWH(i % 2 * 20, i ~/ 2 * 20, 20, 20), Paint()..color = colour);
      }
      final image = (await t.runAsync(() => rec.endRecording().toImage(40, 40)))!;
      final p = packageOf(themeJson(more: {
        'effects': {
          'tab': {
            'layers': [
              {'type': 'stamp', 'sprite': 'fan', 'play': ?play, 'pace': 0.1, 'life': 2, 'size': 100, 'from': 1, 'to': 1, 'in': 0, 'hold': 1},
            ],
          },
        },
      }));
      final edge = GlobalKey();
      await t.pumpWidget(MaterialApp(home: RepaintBoundary(key: edge, child: const EffectStage(child: SizedBox.expand()))));
      ThemeEffects.instance
        ..side = p.dark
        ..films = {'fan': (image: image, film: const Film('fan.webp', 3, 2))}
        ..cue(ThemeCue.tab, at: const Offset(200, 200));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 20)); // well inside the first drawing
      }
      for (final (step, w) in want.indexed) {
        final b = edge.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final bytes = (await t.runAsync(() async => (await (await b.toImage()).toByteData())!))!;
        final at = (200 * b.size.width.toInt() + 200) * 4, colour = Color.fromARGB(255, bytes.getUint8(at), bytes.getUint8(at + 1), bytes.getUint8(at + 2));
        expect(colour, _colours[w], reason: 'step $step');
        for (var i = 0; i < 5; i++) {
          await t.pump(const Duration(milliseconds: 20));
        }
      }
    });
  }
}
