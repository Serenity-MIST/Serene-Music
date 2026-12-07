/// Artist page pieces drawn from board 03: round top buttons, the Play / Shuffle /
/// Follow pills, the "more" menu pill, and a row of 100 px circles.
library;

import 'package:flutter/material.dart';

import '../../../../../design/design.dart';

/// A 96 px round button: [strong] is the ink 20% version (the more button).
class TopRoundButton extends StatelessWidget {
  const TopRoundButton({super.key, required this.icon, required this.tooltip, required this.onTap, this.strong = false});
  final SereneIconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool strong;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: tooltip,
    child: PressableSurface(
      onTap: onTap,
      circle: true,
      color: strong ? SereneColors.ink20 : SereneColors.fill,
      pressed: SereneColors.surface2,
      width: SereneSpace.roundBtn,
      height: SereneSpace.roundBtn,
      alignment: Alignment.center,
      child: SereneIcon(icon, size: dp(44), color: SereneColors.ink),
    ),
  );
}

/// Artist action pill (padding 0 40): the ink Play pill or an outlined one.
class ArtistPill extends StatelessWidget {
  const ArtistPill({super.key, required this.label, required this.icon, required this.onTap, this.primary = false, this.iconSize = 38});
  final String label;
  final SereneIconData icon;
  final VoidCallback? onTap;
  final bool primary;
  final double iconSize;
  @override
  Widget build(BuildContext context) {
    final fg = primary ? SereneColors.ground : SereneColors.ink;
    Widget w = PressableSurface(
      onTap: onTap,
      color: primary ? SereneColors.ink : SereneColors.transparent,
      pressed: primary ? SereneColors.inkPressed : SereneColors.fillStrong,
      borderColor: primary ? null : SereneColors.outline,
      height: SereneSpace.pillH,
      padding: EdgeInsets.symmetric(horizontal: dp(40)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        SereneIcon(icon, size: dp(iconSize), color: fg),
        SizedBox(width: dp(16)),
        Text(label, style: SereneType.button.copyWith(color: fg)),
      ]),
    );
    if (onTap == null) w = Opacity(opacity: 0.35, child: w);
    return w;
  }
}

/// One pill of the open "more" menu (`.menu-pill`).
class MenuPill extends StatelessWidget {
  const MenuPill({super.key, required this.label, required this.icon, required this.onTap});
  final String label;
  final SereneIconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: onTap,
    child: Container(
      height: dp(104),
      padding: EdgeInsets.fromLTRB(dp(36), 0, dp(44), 0),
      decoration: BoxDecoration(
        color: SereneColors.menuPill,
        borderRadius: SereneRadii.pill,
        boxShadow: [BoxShadow(color: SereneColors.shadow50, offset: Offset(0, dp(20)), blurRadius: dp(50))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        SereneIcon(icon, size: dp(40), color: SereneColors.ink),
        SizedBox(width: dp(20)),
        Text(label, style: SereneType.row.copyWith(fontSize: dp(32), height: 1.2)),
      ]),
    ),
  );
}

/// Horizontal strip with the gutter on both sides and 40 px between 210 px columns.
class CircleStrip extends StatelessWidget {
  const CircleStrip({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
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
  );
}
