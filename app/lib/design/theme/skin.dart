/// The colours, letters and shapes a theme brings. The app has its own look; a theme the
/// user added puts these in its place while it is on.
library;

import 'package:flutter/material.dart';

/// One side of a theme, light or dark: what everything is painted with.
@immutable
class Skin {
  const Skin({
    required this.light,
    required this.bg,
    required this.wash,
    required this.panel,
    required this.card,
    required this.card2,
    required this.bar,
    required this.ink,
    required this.ink2,
    required this.ink3,
    required this.on,
    required this.onInk,
    required this.hot,
    required this.gold,
    required this.line,
    required this.dim,
    this.titleFont,
    this.titleWeight = FontWeight.w700,
    this.titleSpace = 0,
    this.heroRadius,
    this.panelRadius,
    this.cardRadius,
  });

  /// Dark words on a light page.
  final bool light;

  /// The page behind everything, the colour at the top of a page, and what lies on it.
  final Color bg, wash, panel, card, card2, bar;

  /// Words: main, second and faint.
  final Color ink, ink2, ink3;

  /// What is on or playing, what is written on that, and the same colour for words.
  final Color on, onInk, hot;
  final Color gold, line, dim;

  /// The family headings are set in; null keeps the app's own.
  final String? titleFont;
  final FontWeight titleWeight;

  /// In em.
  final double titleSpace;

  /// Real pixels; null keeps the app's own.
  final double? heroRadius, panelRadius, cardRadius;

  /// The same without its letters.
  Skin get plainLetters => Skin(light: light, bg: bg, wash: wash, panel: panel, card: card, card2: card2, bar: bar, ink: ink, ink2: ink2, ink3: ink3, on: on, onInk: onInk, hot: hot, gold: gold, line: line, dim: dim, heroRadius: heroRadius, panelRadius: panelRadius, cardRadius: cardRadius);

  /// The one in use; null is the app's own look.
  static Skin? get now => current.value;
  static final current = ValueNotifier<Skin?>(null);

  /// The app's [own] colour, or the theme's in its place.
  static Color or(Color own, Color Function(Skin s) of) {
    final s = now;
    return s == null ? own : of(s);
  }

  /// The app's own ink at some strength, or the theme's at the same.
  static Color inkAs(Color own) => or(own, (s) => s.ink.withValues(alpha: own.a));

  /// Heading letters: the theme's font in place of the app's.
  static TextStyle heading(TextStyle own) {
    final s = now, font = s?.titleFont;
    if (s == null || font == null) return own;
    return own.copyWith(fontFamily: font, fontFamilyFallback: const ['Inter'], fontWeight: s.titleWeight, letterSpacing: (own.fontSize ?? 14) * s.titleSpace);
  }
}
