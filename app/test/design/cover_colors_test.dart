// Fix #17: the screen tint comes from the real cover image.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<Uint8List> _pixels(void Function(Canvas, Size) paint) async {
  const size = Size(96, 96);
  final rec = ui.PictureRecorder();
  paint(Canvas(rec), size);
  final img = await rec.endRecording().toImage(96, 96);
  final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
  return data!.buffer.asUint8List();
}

double _hueGap(Color a, Color b) {
  final d = (HSLColor.fromColor(a).hue - HSLColor.fromColor(b).hue).abs();
  return d > 180 ? 360 - d : d;
}

void main() {
  test('each mockup cover gives a tint of its own hue, at the Low Tide lightness', () async {
    for (final c in SereneCover.values) {
      final px = await _pixels((canvas, size) => CoverPainter(c).paint(canvas, size));
      final got = sereneCoverColorsFromRgba(px);
      final l = HSLColor.fromColor(got.tint).lightness;
      // ignore: avoid_print
      print('${c.name}: tint ${got.tint} (expected hue of ${c.tint}), accent ${got.accent}, accent2 ${got.accent2}');
      expect(l, closeTo(0.2, 0.01), reason: c.name);
      expect(_hueGap(got.tint, c.tint), lessThan(40), reason: '${c.name}: ${got.tint} vs ${c.tint}');
    }
  });

  test('a plain red image gives a dark red tint', () async {
    final px = await _pixels((canvas, size) => canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFD03030)));
    final got = sereneCoverColorsFromRgba(px);
    expect(_hueGap(got.tint, const Color(0xFFD03030)), lessThan(8));
  });

  test('a grey photo gives the slate tint, not a random hue', () async {
    final px = await _pixels((canvas, size) => canvas.drawRect(Offset.zero & size, Paint()..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [const Color(0xFF202020), const Color(0xFFE0E0E0)])));
    final got = sereneCoverColorsFromRgba(px);
    expect(HSLColor.fromColor(got.tint).hue, closeTo(210, 1));
  });

  testWidgets('reads an ImageProvider and caches it', (t) async {
    final px = await t.runAsync(() => _pixels((canvas, size) => canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF2F7A4B))));
    final png = await t.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = const Color(0xFF2F7A4B));
      final img = await rec.endRecording().toImage(64, 64);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    });
    expect(px, isNotNull);
    final provider = MemoryImage(png!);
    final a = await t.runAsync(() => sereneCoverColors(provider));
    final b = await t.runAsync(() => sereneCoverColors(provider));
    expect(_hueGap(a!.tint, const Color(0xFF2F7A4B)), lessThan(8));
    expect(identical(a, b), isTrue);
  });
}
