/// Artist page pieces drawn from board 03: round top buttons, the Play / Shuffle /
/// Follow pills, the "more" menu pill, and a row of 100 px circles.
library;

import 'package:flutter/material.dart';

import '../../motion/collapsing_header.dart' show BarCollapse;
import '../../../../../design/design.dart';
import '../../shelf.dart';

/// A 96 px round button: [strong] is the ink 20% version (the more button).
class TopRoundButton extends StatelessWidget {
  const TopRoundButton({super.key, required this.icon, required this.tooltip, required this.onTap, this.strong = false});
  final SereneIconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool strong;
  Color get _fill => strong ? SereneColors.ink20 : SereneColors.fill;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tooltip,
    child: PressableSurface(
      onTap: onTap,
      circle: true,
      // In a collapsed bar only the icon is left (and the circle while it is pressed).
      color: _fill.withValues(alpha: _fill.a * (1 - BarCollapse.of(context))),
      pressed: SereneColors.surface2,
      width: SereneSpace.roundBtn,
      height: SereneSpace.roundBtn,
      alignment: Alignment.center,
      child: SereneIcon(icon, size: dp(44), color: SereneColors.ink),
    ),
  );
}

/// Artist action pill: the design pill, ink for Play or outlined for the others.
class ArtistPill extends StatelessWidget {
  const ArtistPill({super.key, required this.label, required this.icon, required this.onTap, this.primary = false, this.iconSize = 38});
  final String label;
  final SereneIconData icon;
  final VoidCallback? onTap;
  final bool primary;
  final double iconSize;
  @override
  Widget build(BuildContext context) => SerenePillButton(
        label: label,
        icon: icon,
        kind: primary ? ButtonKind.primary : ButtonKind.outline,
        onPressed: onTap,
      );
}

/// One pill of the open "more" menu (`.menu-pill`).
class MenuPill extends StatelessWidget {
  const MenuPill({super.key, required this.label, required this.icon, required this.onTap});
  final String label;
  final SereneIconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => DecoratedBox(
    // The menu floats over the page, so it keeps its own solid fill and shadow.
    decoration: BoxDecoration(
      color: SereneColors.menuPill,
      borderRadius: SereneRadii.pill,
      boxShadow: [BoxShadow(color: SereneColors.shadow50, offset: Offset(0, dp(20)), blurRadius: dp(50))],
    ),
    child: SerenePillButton(label: label, icon: icon, kind: ButtonKind.outline, onPressed: onTap),
  );
}

/// Horizontal strip with the gutter on both sides and 40 px between 210 px columns.
class CircleStrip extends StatelessWidget {
  const CircleStrip({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => ShelfFade(child: SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    physics: ShelfSnapPhysics(stride: SereneSpace.circleTileW + dp(40)),
    padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0) SizedBox(width: dp(40)),
          children[i],
        ],
      ],
    ),
  ));
}
