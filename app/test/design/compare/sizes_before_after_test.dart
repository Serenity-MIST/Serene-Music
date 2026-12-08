// Round 2 sizes: the same four screens before and after the big-controls pass, side by
// side, written to build/screens/compare/sizes-before-after.png.
//
// "Before" are the Flutter panels of the compare PNGs saved in
// build/screens/compare/before-sizes/ (copied from a run on 8 Dec before the sizes
// change). "After" are the current compare PNGs, so run the compare tests first
// (flutter test test/design/compare), then this file.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _screens = <(String, String)>[
  ('design-library', 'Library list rows'),
  ('design-settings-home', 'Settings home rows'),
  ('design-sleep-timer', 'Sheet with buttons'),
  ('design-home', 'Home chips and mixes'),
];

// compare PNG layout: 3 panels of 1080 x 1920, 24 px apart, 96 px caption on top.
const _panel = Size(1080, 1920);
const _flutterPanelX = 1080 + 24.0;
const _head = 96.0;

void main() {
  testWidgets('sizes before / after', (t) async {
    final dir = '${Directory.current.path}/build/screens/compare';
    final jobs = <(String, ui.Image, ui.Image)>[];
    await t.runAsync(() async {
      Future<ui.Image?> load(String p) async {
        final f = File(p);
        if (!f.existsSync()) return null;
        return decodeImageFromList(await f.readAsBytes());
      }

      for (final (name, label) in _screens) {
        final before = await load('$dir/before-sizes/$name.png');
        final after = await load('$dir/$name.png');
        if (before != null && after != null) jobs.add((label, before, after));
      }
    });
    if (jobs.isEmpty) {
      markTestSkipped('no before-sizes / compare PNGs yet');
      return;
    }
    const k = 0.5; // each panel drawn at half size
    const w = 1080 * k, h = 1920 * k, gap = 24.0, cap = 56.0;
    final width = jobs.length * w + (jobs.length + 1) * gap;
    final height = cap + 2 * (h + cap) + gap;
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    c.drawRect(Offset.zero & Size(width, height), Paint()..color = const Color(0xFF0B0D10));
    void text(String s, Offset o, {double size = 30, FontWeight weight = FontWeight.w700}) {
      final p = TextPainter(text: TextSpan(text: s, style: TextStyle(color: const Color(0xFFF4F1EA), fontSize: size, fontWeight: weight)), textDirection: TextDirection.ltr)..layout();
      p.paint(c, o);
    }

    for (var i = 0; i < jobs.length; i++) {
      final x = gap + i * (w + gap);
      final (label, before, after) = jobs[i];
      text(label, Offset(x, 12), size: 34);
      for (var row = 0; row < 2; row++) {
        final y = cap + row * (h + cap);
        text(row == 0 ? 'Before' : 'After', Offset(x, y - 40), size: 26, weight: FontWeight.w400);
        c.drawImageRect(row == 0 ? before : after, const Rect.fromLTWH(_flutterPanelX, _head, 1080, 1920), Rect.fromLTWH(x, y, w, h), Paint()..filterQuality = FilterQuality.medium);
      }
    }
    final img = await rec.endRecording().toImage(width.round(), height.round());
    final bytes = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
    File('$dir/sizes-before-after.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    expect(File('$dir/sizes-before-after.png').existsSync(), isTrue);
    expect(_panel.width, 1080);
  });
}
