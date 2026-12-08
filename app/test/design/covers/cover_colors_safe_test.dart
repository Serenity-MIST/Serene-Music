// #144, #145, #150: cover colours are safe under ink text, held down in saturation,
// and read off the UI isolate.
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<Uint8List> _solid(Color c, {int size = 64}) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()), Paint()..color = c);
  final img = await rec.endRecording().toImage(size, size);
  return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
}

Future<Uint8List> _png(Color c) async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = c);
  final img = await rec.endRecording().toImage(64, 64);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  const lights = [Color(0xFFF5E27A), Color(0xFFF2F2F2), Color(0xFFBDE8F0), Color(0xFFFFD1DC), Color(0xFFE8F26A), Color(0xFFFFFFFF)];

  test('light covers still give a tint that ink text reads on (>= 4.5:1)', () async {
    for (final c in lights) {
      final got = sereneCoverColorsFromRgba(await _solid(c));
      expect(sereneContrast(SereneColors.ink, got.tint), greaterThanOrEqualTo(4.5), reason: '$c -> ${got.tint}');
    }
  });

  test('sereneInkSafeTint darkens a light tint until it passes and leaves a good one alone', () {
    const light = Color(0xFFE8D090);
    expect(sereneContrast(SereneColors.ink, light), lessThan(4.5));
    final safe = sereneInkSafeTint(light);
    expect(sereneContrast(SereneColors.ink, safe), greaterThanOrEqualTo(4.5));
    expect(HSLColor.fromColor(safe).hue, closeTo(HSLColor.fromColor(light).hue, 3));
    expect(HSLColor.fromColor(safe).lightness, lessThan(HSLColor.fromColor(light).lightness));
    expect(sereneInkSafeTint(SereneColors.tint), SereneColors.tint);
  });

  test('saturation is held down, even for a fully saturated cover', () async {
    for (final c in const [Color(0xFFFF0000), Color(0xFF00FF00), Color(0xFF0000FF), Color(0xFFFFFF00)]) {
      final got = sereneCoverColorsFromRgba(await _solid(c));
      expect(HSLColor.fromColor(got.tint).saturation, lessThanOrEqualTo(0.59), reason: '$c');
      expect(sereneContrast(SereneColors.ink, got.tint), greaterThanOrEqualTo(4.5), reason: '$c');
    }
  });

  test('keeps three colours: a tint and two accents', () async {
    final got = sereneCoverColorsFromRgba(await _solid(const Color(0xFF2F7A4B)));
    expect({got.tint, got.accent, got.accent2}.length, greaterThanOrEqualTo(2));
  });

  test('the read is of a tiny 64 px copy', () {
    expect(sereneCoverReadSize, 64);
  });

  testWidgets('the pixel maths runs on another isolate, and the result is cached for a sync read', (t) async {
    debugClearCoverColors();
    final bytes = await t.runAsync(() => _png(const Color(0xFF2F7A4B)));
    final provider = MemoryImage(bytes!);
    expect(sereneCoverColorsCached(provider), isNull);
    final got = await t.runAsync(() => sereneCoverColors(provider));
    expect(debugLastCoverColorsIsolate, isNotNull);
    expect(debugLastCoverColorsIsolate, isNot(Isolate.current.debugName));
    expect(debugLastCoverColorsIsolate, 'serene-cover-colors');
    expect(sereneCoverColorsCached(provider), got);
    // A second ask is the same cached answer.
    expect(identical(await t.runAsync(() => sereneCoverColors(provider)), got), isTrue);
  });
}
