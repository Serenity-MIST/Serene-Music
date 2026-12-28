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

/// One thing the user does, whose effect they can make smaller, larger or leave out.
enum ThemeMove {
  tap('Taps', {ThemeCue.tap}),
  tab('Tabs', {ThemeCue.tab}),
  page('Opening a page', {ThemeCue.page}),
  song('Picking a song', {ThemeCue.song}),
  play('Play and pause', {ThemeCue.play, ThemeCue.pause}),
  next('Next and back', {ThemeCue.next, ThemeCue.prev}),
  like('Like', {ThemeCue.like, ThemeCue.unlike}),
  shuffle('Shuffle', {ThemeCue.shuffle}),
  drag('Sliders', {ThemeCue.drag, ThemeCue.drop}),
  move('Mouse trail', {ThemeCue.move}),
  mode('Light and dark', {ThemeCue.mode}),
  theme('Changing the theme', {ThemeCue.theme});

  const ThemeMove(this.label, this.cues);
  final String label;
  final Set<ThemeCue> cues;

  static ThemeMove of(ThemeCue cue) => values.firstWhere((m) => m.cues.contains(cue));
}

enum ThemeSize {
  off('Off', 'Off', 0),
  small('Small', 'S', 0.6),
  normal('Normal', 'M', 1),
  large('Large', 'L', 1.4);

  const ThemeSize(this.label, this.short, this.scale);

  /// [short] is for a phone, where four words do not fit beside each other.
  final String label, short;
  final double scale;
}

@immutable
class ThemeChoice {
  const ThemeChoice({this.key, this.daylight = ThemeDaylight.dark, this.off = const {}, this.sizes = const {}});

  /// Null: the app's own look.
  final String? key;
  final ThemeDaylight daylight;
  final Set<ThemePart> off;

  /// The effects that are not at their normal size.
  final Map<ThemeMove, ThemeSize> sizes;

  ThemeSize sizeOf(ThemeMove m) => sizes[m] ?? ThemeSize.normal;
  ThemeChoice sized(ThemeMove m, ThemeSize s) => to(sizes: {...sizes, m: s}..removeWhere((_, v) => v == ThemeSize.normal));

  ThemeChoice to({String? key, ThemeDaylight? daylight, Set<ThemePart>? off, Map<ThemeMove, ThemeSize>? sizes}) => ThemeChoice(key: key ?? this.key, daylight: daylight ?? this.daylight, off: off ?? this.off, sizes: sizes ?? this.sizes);
  ThemeChoice get none => ThemeChoice(daylight: daylight, off: off, sizes: sizes);

  String toJson() => jsonEncode({'key': key, 'daylight': daylight.name, 'off': [for (final p in off) p.name], 'sizes': {for (final s in sizes.entries) s.key.name: s.value.name}});

  static ThemeChoice read(String? json) {
    Object? v;
    try {
      v = json == null ? null : jsonDecode(json);
    } catch (_) {/* the app's own look */}
    if (v is! Map) return const ThemeChoice();
    final off = v['off'], sizes = v['sizes'], moves = ThemeMove.values.asNameMap(), known = ThemeSize.values.asNameMap();
    return ThemeChoice(
      key: v['key'] is String ? v['key'] as String : null,
      daylight: ThemeDaylight.values.asNameMap()[v['daylight']] ?? ThemeDaylight.dark,
      off: {if (off is List) for (final o in off) ?ThemePart.values.asNameMap()[o]},
      sizes: {
        if (sizes is Map)
          for (final s in sizes.entries)
            if ((moves[s.key], known[s.value]) case (final ThemeMove m, final ThemeSize z)) m: z,
      },
    );
  }
}

