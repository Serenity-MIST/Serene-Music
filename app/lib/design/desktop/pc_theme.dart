/// How the PC app looks, as chosen in Settings: one colour for the app, one for what is
/// on, how strong and how round it all is, and the picture on Home. None of it follows
/// the music: a purple Serene stays purple.
library;

import 'package:flutter/material.dart';

import '../theme/skin.dart';

/// A colour the app is painted in: one of ours, or any the user mixes.
@immutable
class PcTheme {
  const PcTheme._(this.name, this.label, this.hue, this.strength);

  /// The colour family of [c]. Only its hue and strength count: the app makes its own
  /// dark and light from them, so words can always be read.
  factory PcTheme.mixed(Color c) {
    final h = HSLColor.fromColor(c);
    return PcTheme._(hexOf(c), 'Your own', h.hue, h.saturation);
  }

  static const purple = PcTheme._('purple', 'Purple', 264, 0.82);
  static const blue = PcTheme._('blue', 'Blue', 217, 0.86);
  static const teal = PcTheme._('teal', 'Teal', 180, 0.62);
  static const green = PcTheme._('green', 'Green', 146, 0.55);
  static const amber = PcTheme._('amber', 'Amber', 35, 0.87);
  static const red = PcTheme._('red', 'Red', 356, 0.78);
  static const pink = PcTheme._('pink', 'Pink', 328, 0.80);
  static const grey = PcTheme._('grey', 'Grey', 220, 0.10);
  static const values = [purple, blue, teal, green, amber, red, pink, grey];

  /// What is saved: a name of ours, or `#rrggbb`.
  final String name;
  final String label;

  /// On the colour wheel, 0 to 360.
  final double hue;
  final double strength;

  static final now = ValueNotifier<PcTheme>(purple);

  /// The colour the app is in: an imported theme's while one is on.
  static PcTheme get worn => switch (Skin.now) {
    final s? => PcTheme.mixed(s.on),
    _ => now.value,
  };

  /// The device setting it is kept in.
  static const settingKey = 'pc_theme';

  static PcTheme named(Object? name) {
    for (final t in values) {
      if (t.name == name) return t;
    }
    final c = colorOf(name);
    return c == null ? purple : PcTheme.mixed(c);
  }

  bool get mixed => name.startsWith('#');

  Color tone(double light, [double part = 1]) => near(0, light, part);

  /// A neighbour of the colour, [by] degrees round the wheel: tells cards apart
  /// without leaving the theme.
  Color near(double by, double light, [double part = 1]) => HSLColor.fromAHSL(1, (hue + by) % 360, (strength * part).clamp(0, 1), light).toColor();

  /// Buttons, what is on, what is playing, unless another colour was picked for them.
  Color get accent => readable(tone(strength < 0.2 ? 0.82 : 0.68));

  @override
  bool operator ==(Object other) => other is PcTheme && other.name == name;
  @override
  int get hashCode => name.hashCode;
}

String hexOf(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

/// `#rrggbb`, with or without the #. Null when it is not a colour.
Color? colorOf(Object? text) {
  final m = text is String ? RegExp(r'^#?([0-9a-fA-F]{6})$').firstMatch(text.trim()) : null;
  return m == null ? null : Color(0xFF000000 | int.parse(m[1]!, radix: 16));
}

/// [c], made lighter only as far as it takes to read it on the dark page, and to read
/// dark words on it.
Color readable(Color c) {
  var h = HSLColor.fromColor(c);
  while (h.toColor().computeLuminance() < 0.24 && h.lightness < 1) {
    h = h.withLightness((h.lightness + 0.01).clamp(0, 1));
  }
  return h.toColor();
}

/// How much of the colour is in the app.
enum PcGlow {
  strong('Strong', 1, 1),
  soft('Soft', 0.62, 0.85),
  dark('Dark', 0.3, 0.35);

  const PcGlow(this.label, this.light, this.colour);
  final String label;

  /// The part of the light, and of the colour, that is left at the top of a page.
  final double light, colour;
}

/// How round panels, cards and buttons are.
enum PcCorners {
  more('Extra round', 1.5),
  round('Round', 1),
  slight('Slightly round', 0.4);

  const PcCorners(this.label, this.by);
  final String label;
  final double by;
}

/// How big everything is.
enum PcZoom {
  small('Small', 0.88),
  normal('Normal', 1),
  large('Large', 1.12),
  huge('Extra large', 1.25);

  const PcZoom(this.label, this.by);
  final String label;
  final double by;
}

/// How big the covers and the big names at the top of pages are, beside the rest.
enum PcBig {
  small('Small', 0.75),
  normal('Normal', 1),
  big('Big', 1.35);

  const PcBig(this.label, this.by);
  final String label;
  final double by;
}

/// The picture at the top of Home.
enum PcPicture {
  gate('Gate', 'hero'),
  pagoda('Pagoda', 'wide_lantern'),
  blossom('Blossom', 'wide_bloom'),
  city('City', 'wide_ember'),
  sea('Sea', 'wide_lowTide'),
  mountains('Mountains', 'wide_mist'),
  stars('Stars', 'wide_north'),
  desert('Desert', 'wide_dust'),
  own('Your own', ''),
  none('No picture', '');

  const PcPicture(this.label, this.file);
  final String label, file;
  String get asset => 'assets/scenes/$file.webp';
}

/// The choices beside the colour.
class PcLook {
  PcLook._();

  /// Null: the app's own colour.
  static final accent = ValueNotifier<Color?>(null);
  static final glow = ValueNotifier(PcGlow.strong);
  static final corners = ValueNotifier(PcCorners.round);
  static final picture = ValueNotifier(PcPicture.gate);
  static final size = ValueNotifier(PcZoom.normal);
  static final big = ValueNotifier(PcBig.normal);

  /// Where the user's own picture is kept.
  static final ownPicture = ValueNotifier<String?>(null);

  static const accentKey = 'pc_accent', glowKey = 'pc_glow', cornersKey = 'pc_corners', pictureKey = 'pc_picture', ownPictureKey = 'pc_picture_file', sizeKey = 'pc_size', bigKey = 'pc_covers';
  static const keys = [PcTheme.settingKey, accentKey, glowKey, cornersKey, pictureKey, ownPictureKey, sizeKey, bigKey];

  /// Everything the look depends on.
  static final all = Listenable.merge([Skin.current, PcTheme.now, accent, glow, corners, picture, ownPicture, size, big]);

  /// What is on, what is playing, the main button.
  static Color get on => Skin.now != null ? Skin.now!.on : accent.value == null ? PcTheme.now.value.accent : readable(accent.value!);

  /// Takes a saved value. One it does not know is the first choice.
  static void take(String key, Object? v) {
    switch (key) {
      case PcTheme.settingKey:
        PcTheme.now.value = PcTheme.named(v);
      case accentKey:
        accent.value = v == null || v == '' ? null : PcTheme.values.where((t) => t.name == v).firstOrNull?.accent ?? colorOf(v);
      case glowKey:
        glow.value = PcGlow.values.asNameMap()[v] ?? PcGlow.strong;
      case cornersKey:
        corners.value = PcCorners.values.asNameMap()[v] ?? PcCorners.round;
      case pictureKey:
        picture.value = PcPicture.values.asNameMap()[v] ?? PcPicture.gate;
      case sizeKey:
        size.value = PcZoom.values.asNameMap()[v] ?? PcZoom.normal;
      case bigKey:
        big.value = PcBig.values.asNameMap()[v] ?? PcBig.normal;
      case ownPictureKey:
        ownPicture.value = v is String && v.isNotEmpty ? v : null;
    }
  }

  static void reset() {
    for (final k in keys) {
      take(k, null);
    }
  }
}

/// The app's chosen colour, as strong as was asked for.
class PcTones {
  PcTones._();
  static PcGlow get _glow => PcLook.glow.value;

  /// What the window, its panels and cards are made of.
  static Color surface(double light, double part) => PcTheme.now.value.tone(light, part * _glow.colour);

  /// The top of a page.
  static Color get wash => Skin.or(surface(0.235 * _glow.light, 0.62), (s) => s.wash);

  /// The deep end of a coloured card, and a page's head once it is stuck to the top.
  static Color get stuck => Skin.or(surface(0.05 + 0.065 * _glow.light, 0.55), (s) => s.card);
}

/// Draws everything under it again when the look changes. Colours are read where they
/// are used, so each part has to be asked once more; nothing is thrown away.
class PcRepaint extends StatefulWidget {
  const PcRepaint({super.key, required this.builder});
  final WidgetBuilder builder;
  @override
  State<PcRepaint> createState() => _PcRepaintState();
}

class _PcRepaintState extends State<PcRepaint> {
  @override
  void initState() {
    super.initState();
    PcLook.all.addListener(_again);
  }

  @override
  void dispose() {
    PcLook.all.removeListener(_again);
    super.dispose();
  }

  void _again() {
    void ask(Element e) {
      e.markNeedsBuild();
      e.visitChildren(ask);
    }

    ask(context as Element);
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}
