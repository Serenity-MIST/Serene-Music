/// What the user chose about themes: which one, its light or dark side, and what is off.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'theme_package.dart';

enum ThemeDaylight {
  dark('Dark'),
  light('Light'),
  device('Same as device');

  const ThemeDaylight(this.label);
  final String label;
}

/// What can be turned off, each on its own.
enum ThemePart {
  effects('Effects', 'Everything that moves when you press things.'),
  taps('Tap effects', 'The small ones for taps, tabs and songs.'),
  actions('Like, play and skip effects', 'The bigger ones.'),
  trails('Slider and mouse trail', 'What follows your finger or the mouse.'),
  wide('Full-screen effects', 'When the theme or light and dark change.'),
  code('The theme\'s own animations', 'Movements its maker wrote. They run in a locked box that can only draw.'),
  opening('Opening animation', 'The theme\'s own when Serene opens.'),
  ring('Ring round the cover', 'The decoration round the playing song.'),
  ringTurns('Turn the ring', 'It turns slowly while music plays.'),
  pictures('Background pictures', 'The paintings behind Home.'),
  letters('Theme letters', 'The font of the big names.');

  const ThemePart(this.label, this.about);
  final String label, about;

  /// The switch that has to be on for this one to matter.
  ThemePart? get under => switch (this) {
    taps || actions || trails || wide || code => effects,
    ringTurns => ring,
    _ => null,
  };

  static ThemePart of(ThemeCue cue) => switch (cue) {
    ThemeCue.tap || ThemeCue.tab || ThemeCue.page || ThemeCue.song => taps,
    ThemeCue.drag || ThemeCue.drop || ThemeCue.move => trails,
    ThemeCue.theme || ThemeCue.mode => wide,
    _ => actions,
  };
}

@immutable
class ThemeChoice {
  const ThemeChoice({this.key, this.daylight = ThemeDaylight.dark, this.off = const {}});

  /// Null: the app's own look.
  final String? key;
  final ThemeDaylight daylight;
  final Set<ThemePart> off;

  ThemeChoice to({String? key, ThemeDaylight? daylight, Set<ThemePart>? off}) => ThemeChoice(key: key ?? this.key, daylight: daylight ?? this.daylight, off: off ?? this.off);
  ThemeChoice get none => ThemeChoice(daylight: daylight, off: off);

  String toJson() => jsonEncode({'key': key, 'daylight': daylight.name, 'off': [for (final p in off) p.name]});

  static ThemeChoice read(String? json) {
    Object? v;
    try {
      v = json == null ? null : jsonDecode(json);
    } catch (_) {/* the app's own look */}
    if (v is! Map) return const ThemeChoice();
    final off = v['off'];
    return ThemeChoice(
      key: v['key'] is String ? v['key'] as String : null,
      daylight: ThemeDaylight.values.asNameMap()[v['daylight']] ?? ThemeDaylight.dark,
      off: {if (off is List) for (final o in off) ?ThemePart.values.asNameMap()[o]},
    );
  }
}

