// Writes the pre-Android-8 launcher PNGs (mipmap-*/ic_launcher.png) from the same
// logo painter: the full blossom on a ground-coloured circle. Run from app/:
//   flutter test tool/brand/legacy_icons_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  testWidgets('legacy launcher icons', (t) async {
    const sizes = {'mdpi': 48, 'hdpi': 72, 'xhdpi': 96, 'xxhdpi': 144, 'xxxhdpi': 192};
    await t.runAsync(() async {
      for (final e in sizes.entries) {
        final s = e.value.toDouble();
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        c.drawCircle(Offset(s / 2, s / 2), s / 2, Paint()..color = SereneColors.ground);
        // Petals reach about 95 units; keep them inside 0.78 of the radius.
        SereneBloomPainter(time: 10, centre: Offset(s / 2, s / 2), unit: s / 2 * 0.78 / 95).paint(c, Size(s, s));
        final img = await rec.endRecording().toImage(e.value, e.value);
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('android/app/src/main/res/mipmap-${e.key}/ic_launcher.png').writeAsBytesSync(png!.buffer.asUint8List());
      }
    });
  });
}
