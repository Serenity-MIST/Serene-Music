// The picture behind an opening: a colour, or a gradient written like in CSS.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/theme/opening.dart';

import '../../core/themes/theme_files.dart';

void main() {
  final side = packageOf(themeJson()).dark!;

  test('a gradient from top to bottom', () {
    final (last, g) = ThemeOpening.groundOf('linear-gradient(#B9BCCB 0,#D3D5DF 38%,#F8F7F9 100%)', side);
    expect(last, const Color(0xFFF8F7F9));
    final l = g! as LinearGradient;
    expect((l.begin, l.end), (Alignment.topCenter, Alignment.bottomCenter));
    expect(l.colors.first, const Color(0xFFB9BCCB));
    expect(l.stops, [0, 0.38, 1]);
  });

  test('with its direction, a see-through colour and no places', () {
    final l = ThemeOpening.groundOf('linear-gradient(to bottom, rgba(0,0,0,.5), #ffffff, #000000)', side).$2! as LinearGradient;
    expect(l.stops, [0, 0.5, 1]);
    expect(l.colors.first.a, closeTo(0.5, 0.01));
  });

  test('a plain colour, and nonsense gives the theme its own ground', () {
    expect(ThemeOpening.groundOf('#102030', side), (const Color(0xFF102030), null));
    expect(ThemeOpening.groundOf('linear-gradient(red-ish 0,blue 1)', side), (side.skin.bg, null));
  });
}
