// Fix round 2, #12: a sheet of the ambience at 8 moments, both styles (no "before").
// Writes build/screens/compare/ambience.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

const _cols = 8;

Widget _tile(SereneAmbienceStyle style, int i) => SizedBox(
      width: 180,
      height: 360,
      child: ColoredBox(
        color: style == SereneAmbienceStyle.calm ? SereneColors.calmBase : SereneColors.npMid,
        child: SereneAmbience(
          key: ValueKey('$style$i'),
          colors: SereneCoverColors.fallback,
          style: style,
          bpm: 72,
          child: Align(
            alignment: const Alignment(0, -0.45),
            child: Container(width: 110, height: 110, decoration: BoxDecoration(color: const Color(0xFF145561), borderRadius: BorderRadius.circular(14))),
          ),
        ),
      ),
    );

void main() {
  testWidgets('ambience sheet', (t) async {
    final key = GlobalKey();
    t.view.physicalSize = const Size(180.0 * _cols + 90, 2 * 360 + 120);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(RepaintBoundary(
      key: key,
      child: MediaQuery(
        data: const MediaQueryData(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: ColoredBox(
            color: SereneColors.ground,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (final style in SereneAmbienceStyle.values)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    for (var i = 0; i < _cols; i++) Padding(padding: const EdgeInsets.symmetric(horizontal: 5), child: _tile(style, i)),
                  ]),
                ),
            ]),
          ),
        ),
      ),
    ));
    await t.pump(const Duration(seconds: 2));
    // Move each tile to a different moment: the beat steps through 8 phases (0.125 of a
    // beat apart) and the drift differs a lot between tiles.
    for (final e in find.byType(SereneAmbience).evaluate()) {
      final s = (e as StatefulElement).state as SereneAmbienceState;
      final i = int.parse((e.widget.key! as ValueKey<String>).value.replaceAll(RegExp(r'[^0-9]'), ''));
      final style = (e.widget as SereneAmbience).style;
      s.step(0.0);
      final beat = 60 / 72;
      // land phase on i/8 of a beat, plus a long walk for the drift
      final target = i / 8 * beat;
      final cur = s.phase * beat;
      s.step(((target - cur) % beat + beat) % beat + i * (style == SereneAmbienceStyle.calm ? 9.0 : 6.0) / 1.0);
    }
    await t.pump();
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final png = await t.runAsync(() async {
      final img = await boundary.toImage();
      return img.toByteData(format: ui.ImageByteFormat.png);
    });
    File('$screensDir/compare/ambience.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}
