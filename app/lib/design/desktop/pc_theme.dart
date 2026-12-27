/// The one colour the PC app is painted in, chosen in Settings. It never follows the
/// music: a purple Serene stays purple.
library;

import 'package:flutter/material.dart';

/// The colours to choose from.
enum PcTheme {
  purple('Purple', 264, 0.82),
  blue('Blue', 217, 0.86),
  teal('Teal', 180, 0.62),
  green('Green', 146, 0.55),
  amber('Amber', 35, 0.87),
  red('Red', 356, 0.78),
  pink('Pink', 328, 0.80),
  grey('Grey', 220, 0.10);

  const PcTheme(this.label, this.hue, this.strength);
  final String label;

  /// On the colour wheel, 0 to 360.
  final double hue;
  final double strength;

  static final now = ValueNotifier<PcTheme>(PcTheme.purple);

  /// The device setting it is kept in.
  static const settingKey = 'pc_theme';

  static PcTheme named(Object? name) => values.asNameMap()[name] ?? purple;

  Color tone(double light, [double part = 1]) => HSLColor.fromAHSL(1, hue, (strength * part).clamp(0, 1), light).toColor();

  /// A neighbour of the colour, [by] degrees round the wheel: tells cards apart
  /// without leaving the theme.
  Color near(double by, double light, [double part = 1]) => HSLColor.fromAHSL(1, (hue + by) % 360, (strength * part).clamp(0, 1), light).toColor();

  /// Buttons, what is on, what is playing. Dark words read on it.
  Color get accent => tone(this == grey ? 0.82 : 0.68);
}

/// Draws everything under it again when the colour changes. Colours are read where they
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
    PcTheme.now.addListener(_again);
  }

  @override
  void dispose() {
    PcTheme.now.removeListener(_again);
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
