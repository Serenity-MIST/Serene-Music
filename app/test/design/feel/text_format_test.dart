// Steady-width numbers, natural times and counts.
import 'dart:ui' show FontFeature;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  test('sereneDuration: no leading zero on minutes, hours only when needed', () {
    expect(sereneDuration(const Duration(minutes: 3, seconds: 7)), '3:07');
    expect(sereneDuration(Duration.zero), '0:00');
    expect(sereneDuration(const Duration(seconds: 59)), '0:59');
    expect(sereneDuration(const Duration(minutes: 12, seconds: 5)), '12:05');
    expect(sereneDuration(const Duration(minutes: 59, seconds: 59)), '59:59');
    expect(sereneDuration(const Duration(hours: 1, minutes: 2, seconds: 3)), '1:02:03');
    expect(sereneDuration(const Duration(hours: 10)), '10:00:00');
    expect(sereneDuration(const Duration(milliseconds: 3999)), '0:03', reason: 'cut, not rounded');
    expect(sereneDuration(const Duration(seconds: -5)), '0:00');
  });

  test('sereneLength: "1 h 12 min", "45 min"', () {
    expect(sereneLength(const Duration(hours: 1, minutes: 12)), '1 h 12 min');
    expect(sereneLength(const Duration(minutes: 45)), '45 min');
    expect(sereneLength(const Duration(hours: 2)), '2 h');
    expect(sereneLength(const Duration(minutes: 59, seconds: 40)), '1 h', reason: 'rounds to the nearest minute');
    expect(sereneLength(const Duration(seconds: 20)), '1 min');
    expect(sereneLength(Duration.zero), '0 min');
    expect(sereneLength(const Duration(hours: 25, minutes: 5)), '25 h 5 min');
  });

  test('sereneCount: one is singular, everything else plural', () {
    expect(sereneCount(1, 'song'), '1 song');
    expect(sereneCount(12, 'song'), '12 songs');
    expect(sereneCount(0, 'song'), '0 songs');
    expect(sereneCount(1, 'library', 'libraries'), '1 library');
    expect(sereneCount(3, 'library', 'libraries'), '3 libraries');
  });

  test('tabular adds tabular figures once and keeps the rest of the style', () {
    final base = SereneType.row.copyWith(fontFeatures: [const FontFeature.oldstyleFigures()]);
    final t = base.tabular;
    expect(t.fontFeatures!.map((f) => f.feature), containsAll(['onum', 'tnum']));
    expect(t.fontSize, base.fontSize);
    expect(t.tabular.fontFeatures!.where((f) => f.feature == 'tnum').length, 1);
    expect(SereneType.meta.tabular.fontFeatures!.single.feature, 'tnum');
  });
}
