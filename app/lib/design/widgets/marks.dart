import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../core/desktop/desktop.dart';
import '../desktop/pc_kit.dart';
import '../fit.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';
import 'buttons.dart' show pcGlyph;
import 'fit_label.dart';

enum SourceHealth { ok, slow, down }

/// Health dot (`.dot`, 24 px): green working, yellow slow, red down. Settings > Music
/// sources, switch source.
class HealthDot extends StatelessWidget {
  const HealthDot(this.health, {super.key, this.size = 24 / 2.7});
  final SourceHealth health;
  final double size;
  static Color colorOf(SourceHealth h) => switch (h) {
        SourceHealth.ok => SereneColors.ok,
        SourceHealth.slow => SereneColors.warn,
        SourceHealth.down => SereneColors.bad,
      };
  @override
  Widget build(BuildContext context) => Semantics(
        label: switch (health) {
          SourceHealth.ok => 'Working',
          SourceHealth.slow => 'Slow',
          SourceHealth.down => 'Down',
        },
        child: Container(width: size, height: size, decoration: BoxDecoration(shape: BoxShape.circle, color: colorOf(health))),
      );
}

enum TagTone { neutral, ink, amber, ghost, outline }

/// Small pill label (`.tag` on the Settings board: 64 px high, 700 28 px text) such as
/// "Update", "Connected", "Roll back", "Unhide".
///
/// [small] is the 56 px version of Stats and the downloads list ("Hidden"): quieter grey
/// text on the neutral tone.
class SereneTag extends StatelessWidget {
  const SereneTag(this.label, {super.key, this.tone = TagTone.neutral, this.icon, this.onTap, this.small = false});
  final String label;
  final TagTone tone;

  /// A [SereneIconData] (or an old Material [IconData]).
  final Object? icon;
  final VoidCallback? onTap;
  final bool small;

  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      final on = tone == TagTone.ink || tone == TagTone.amber;
      if (onTap != null) return Align(alignment: Alignment.centerLeft, widthFactor: 1, heightFactor: 1, child: PcButton(label, icon: pcGlyph(icon), strong: on, onTap: onTap));
      return Container(
        padding: EdgeInsets.symmetric(horizontal: px(8), vertical: px(3)),
        decoration: BoxDecoration(color: on ? PcColors.selected : PcColors.hover, borderRadius: PcRadius.control),
        child: Text(label, style: PcType.meta.copyWith(color: tone == TagTone.amber ? SereneColors.on : null)),
      );
    }
    final (bg, fg, border) = switch (tone) {
      TagTone.neutral => (SereneColors.tagFill, small ? SereneColors.ink2 : SereneColors.ink, null),
      TagTone.ink => (SereneColors.ink, SereneColors.ground, null),
      TagTone.amber => (SereneColors.on, SereneColors.ground, null),
      TagTone.ghost => (SereneColors.transparent, SereneColors.ink2, SereneColors.ghostLine),
      TagTone.outline => (SereneColors.transparent, SereneColors.ink, SereneColors.outlineStrong),
    };
    return Semantics(
      button: onTap != null,
      container: onTap != null,
      onTap: onTap,
      child: GestureDetector(
      excludeFromSemantics: true,
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: BoxConstraints(minHeight: SereneFit.realDp(context, small ? SereneSizes.tagSmall : SereneSizes.tag)),
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, small ? 12 : 14)),
        decoration: ShapeDecoration(color: bg, shape: StadiumBorder(side: border == null ? BorderSide.none : BorderSide(color: border, width: dp(3)))),
        child: LayoutBuilder(builder: (context, c) {
          final text = SereneFitLabel(label, style: SereneType.tag.copyWith(color: fg, fontWeight: tone == TagTone.ghost ? FontWeight.w400 : FontWeight.w700));
          return Row(mainAxisSize: MainAxisSize.min, children: [
            if (icon != null) ...[sereneGlyph(icon, size: SereneFit.realDp(context, 16), color: fg), SizedBox(width: SereneFit.realDp(context, 6))],
            if (c.hasBoundedWidth) Flexible(child: text) else text,
          ]);
        }),
      ),
    ),
    );
  }
}

/// Letter in a circle with an optional health dot on its edge (`.pi`): source / plugin
/// badge. Settings > Music sources, provider priority. 84 px, or 104 px with a 40 px
/// letter in the installed-sources block ([fontSize]).
class PluginBadge extends StatelessWidget {
  const PluginBadge({super.key, required this.letter, this.health, this.size = 56 / SereneSizes.testScale, this._ringColor, this.fontSize});
  final String letter;
  final SourceHealth? health;
  final double size;

  /// Colour of the gap ring round the dot; match the background it sits on.
  final Color? _ringColor;
  Color get ringColor => _ringColor ?? SereneColors.surface;

  /// Letter size in dp; defaults to 36/84 of [size].
  final double? fontSize;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: Stack(clipBehavior: Clip.none, children: [
          Container(
            decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface2),
            alignment: Alignment.center,
            child: Text(letter, style: TextStyle(fontFamily: SereneType.family, fontWeight: FontWeight.w700, fontSize: fontSize ?? size * 36 / 84, color: SereneColors.ink)),
          ),
          if (health != null)
            // 28 px dot, 4 px past the circle's edge, with a 6 px ring round it.
            Positioned(
              right: -dp(4 + 6),
              bottom: -dp(4 + 6),
              child: Container(
                decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: ringColor, width: dp(6))),
                child: HealthDot(health!, size: dp(28)),
              ),
            ),
        ]),
      );
}

/// Profile avatar: initial in a circle ringed red to amber (logo red: brand moment).
/// 200 px, an 8 px ring, a surface2 disc and a 900-weight initial at 0.4 of the size.
class AvatarRing extends StatelessWidget {
  const AvatarRing({super.key, required this.initial, this.size = 200 / 2.7});
  final String initial;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * 0.04),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          // CSS conic-gradient(#d71a20, #f2a541, #d71a20) starts at the top.
          gradient: SweepGradient(colors: [SereneColors.bloom, SereneColors.on, SereneColors.bloom], transform: const GradientRotation(-math.pi / 2)),
        ),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface2),
          child: Text(initial, style: TextStyle(fontFamily: SereneType.family, fontWeight: FontWeight.w900, fontSize: size * 0.4, color: SereneColors.ink)),
        ),
      );
}

/// Radio mark for single-choice lists (switch source, sleep timer): 60 px ring, an amber
/// disc with a dark tick when on.
class RadioMark extends StatelessWidget {
  const RadioMark({super.key, required this.on, this.size = 26 / SereneSizes.testScale});
  final bool on;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        // "selected" on a row, read as part of the row's own text.
        inMutuallyExclusiveGroup: true,
        checked: on,
        child: AnimatedContainer(
        duration: SereneMotion.quick,
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: on ? SereneColors.on : SereneColors.transparent,
          border: on ? null : Border.all(color: SereneColors.outline, width: dp(4)),
        ),
        child: on ? SereneIcon(SereneIcons.checkBold, size: size * 0.6, color: SereneColors.ground) : null,
        ),
      );
}

/// Circle toggle for weekdays on the alarm (`.day`, 112 px; amber = on).
class DayCircle extends StatelessWidget {
  const DayCircle({super.key, required this.label, required this.on, this.onTap, this.size = 44 / SereneSizes.testScale});
  final String label;
  final bool on;
  final VoidCallback? onTap;
  final double size;
  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        toggled: on,
        enabled: onTap != null,
        label: label,
        excludeSemantics: true,
        onTap: onTap,
        child: GestureDetector(
        excludeFromSemantics: true,
        onTap: onTap,
        child: AnimatedContainer(
          duration: SereneMotion.quick,
          width: size,
          height: size,
          alignment: Alignment.center,
          decoration: BoxDecoration(shape: BoxShape.circle, color: on ? SereneColors.on : SereneColors.surface),
          child: Text(label, style: TextStyle(fontFamily: SereneType.family, fontWeight: FontWeight.w700, fontSize: size * 36 / 112, color: on ? SereneColors.ground : SereneColors.ink2)),
        ),
        ),
      );
}
