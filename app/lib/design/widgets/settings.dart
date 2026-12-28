import 'package:flutter/material.dart';
import 'dart:math' as math;

import '../../core/desktop/desktop.dart';
import '../desktop/pc_kit.dart';
import '../fit.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';
import 'buttons.dart';
import 'controls.dart';
import 'pressable.dart';
import '../text_format.dart';
import 'marks.dart';

/// Small grey label above a group ("Wake up to", "On the lock screen", "Wi-Fi").
/// [bold] is the section heading look ("Quality", "Volume": ink, bold). [compact] is the
/// tighter spacing of the Playback and Downloads pages. [top] and [bottom] (dp) override
/// the gaps where one screen sets its own.
class GroupLabel extends StatelessWidget {
  const GroupLabel(this.text, {super.key, this.bold = false, this.compact = false, this.top, this.bottom});
  final String text;
  final bool bold;
  final bool compact;
  final double? top;
  final double? bottom;
  @override
  Widget build(BuildContext context) => isDesktop ? PcGroupName(text) : Padding(
        padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 20), top ?? SereneFit.realDp(context, compact ? 16 : 24), 0, bottom ?? SereneFit.realDp(context, 8)),
        child: Semantics(header: true, child: Text(text, style: bold ? SereneType.meta.copyWith(color: SereneColors.ink, fontWeight: FontWeight.w700) : SereneType.meta)),
      );
}

/// Surface group pill (radius 60 px) holding settings rows split by hairlines.
/// Every Settings category page. [flush] drops the 10 px top and bottom padding
/// (the installed sources block).
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, required this.children, this.flush = false});
  final List<Widget> children;
  final bool flush;
  @override
  Widget build(BuildContext context) => isDesktop ? PcGroup(children: children) : Container(
        padding: EdgeInsets.symmetric(vertical: flush ? 0 : SereneFit.realDp(context, 6)),
        decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
        child: Column(children: [
          // The hairline is drawn over the top 2 px of the row (an inset shadow in the
          // mockup), so it adds no height.
          for (var i = 0; i < children.length; i++)
            i == 0
                ? children[i]
                : Stack(children: [
                    children[i],
                    Positioned(left: 0, right: 0, top: 0, height: dp(2), child: ExcludeSemantics(child: IgnorePointer(child: ColoredBox(color: SereneColors.line)))),
                  ]),
        ]),
      );
}

/// A line of text. Round 2: no fixed line box, so rows grow with a big text scale.
class _Line extends StatelessWidget {
  const _Line(this.text, this.style);
  final String text;
  final TextStyle style;
  @override
  Widget build(BuildContext context) => Text(text, style: style);
}

class _RowText extends StatelessWidget {
  const _RowText(this.title, this.subtitle, this.subtitleWidget, {this.subtitleGap = 2, this.pill = false});
  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final double subtitleGap;

  /// Settings home pill: Chrome "normal" line height (1.21) for both lines.
  final bool pill;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _Line(title, isDesktop ? PcType.row : SereneType.row),
        if (subtitleWidget != null) Padding(padding: EdgeInsets.only(top: SereneFit.realDp(context, subtitleGap)), child: subtitleWidget)
        else if (subtitle != null) Padding(padding: EdgeInsets.only(top: SereneFit.realDp(context, subtitleGap)), child: _Line(subtitle!, isDesktop ? PcType.meta : SereneType.meta)),
      ]);
}

/// Settings row with a switch. Put inside [SettingsGroup].
/// Normalise volume, Private session, Fade in, Smart downloads. [compact] is the tighter
/// row of the Playback and Downloads pages (96 px high, 14 px padding).
class ToggleRow extends StatelessWidget {
  const ToggleRow({super.key, required this.title, this.subtitle, this.icon, required this.value, required this.onChanged, this.compact = false});
  final String title;
  final String? subtitle;

  /// A [SereneIconData] (or, while screens move over, an old Material [IconData]).
  final Object? icon;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final bool compact;
  @override
  Widget build(BuildContext context) => SerenePressable(
        shape: const RoundedRectangleBorder(borderRadius: SereneRadii.group),
        scale: false,
        button: false,
        // One node for the whole row: "Fade in, on", a switch you can double-tap. The
        // switch inside is hidden so it is not read a second time.
        semanticLabel: subtitle == null ? title : '$title, $subtitle',
        toggled: value,
        announceWhenDisabled: true,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: Container(
          constraints: BoxConstraints(minHeight: isDesktop ? px(56) : SereneFit.realDp(context, compact ? SereneSizes.settingsRowHCompact : SereneSizes.settingsRowH)),
          padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 20), vertical: SereneFit.realDp(context, 8)),
          alignment: Alignment.centerLeft,
          child: Row(children: [
            if (icon != null) ...[sereneGlyph(icon, size: isDesktop ? px(18) : SereneFit.realDp(context, SereneSizes.rowIcon), color: SereneColors.ink), SizedBox(width: SereneFit.realDp(context, 14))],
            Expanded(child: _RowText(title, subtitle, null)),
            SizedBox(width: SereneFit.realDp(context, 14)),
            ExcludeSemantics(child: SereneSwitch(value: value, onChanged: onChanged)),
          ]),
        ),
      );
}

/// Settings row that opens something: icon, title, state line, chevron.
///
/// * [grouped] true: sits inside a [SettingsGroup] (icon 48 px, chevron, 110 px high).
/// * [grouped] false with an [icon]: its own 150 px pill with a round 104 px icon disc
///   (Settings home: Playback, Downloads...).
/// * [grouped] false with a [leading] widget: a list pill (`.row.pilled`, 120 px high).
///
/// [trailing] sits before the chevron (a count, a tag). [compact] is the tighter row of
/// the Playback and Downloads pages.
class NavRow extends StatelessWidget {
  const NavRow({super.key, required this.title, this.subtitle, this.subtitleWidget, this.icon, this.leading, this.trailing, this.onTap, this.grouped = false, this.chevron = true, this.compact = false});
  final String title;
  final String? subtitle;

  /// Rich second line, e.g. [HealthLine].
  final Widget? subtitleWidget;

  /// A [SereneIconData] (or, while screens move over, an old Material [IconData]).
  final Object? icon;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool grouped;
  final bool chevron;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    // Alone, it is a group of one.
    if (isDesktop && !grouped) {
      return PcGroup(children: [
        NavRow(title: title, subtitle: subtitle, subtitleWidget: subtitleWidget, icon: icon, leading: leading, trailing: trailing, onTap: onTap, chevron: chevron, grouped: true),
      ]);
    }
    double r(double v) => SereneFit.realDp(context, v);
    final chev = SereneIcon(SereneIcons.chevronRight, size: isDesktop ? px(16) : r(SereneSizes.chevron), color: SereneColors.ink3);
    if (grouped) {
      final lead = leading ?? (icon != null ? sereneGlyph(icon, size: isDesktop ? px(18) : r(SereneSizes.rowIcon), color: SereneColors.ink) : null);
      return PressableSurface(
        onTap: onTap,
        button: true,
        borderRadius: SereneRadii.group,
        pressed: SereneColors.surface2,
        padding: EdgeInsets.symmetric(horizontal: r(20), vertical: r(8)),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: isDesktop ? px(56) - r(16) : r(compact ? SereneSizes.settingsRowHCompact : SereneSizes.settingsRowH) - r(16)),
          child: Row(children: [
            if (lead != null) ...[lead, SizedBox(width: r(14))],
            Expanded(child: _RowText(title, subtitle, subtitleWidget)),
            if (trailing != null) ...[SizedBox(width: r(14)), trailing!],
            if (chevron) ...[SizedBox(width: r(10)), chev],
          ]),
        ),
      );
    }
    if (leading == null && icon != null) {
      // Settings home category pill.
      return PressableSurface(
        onTap: onTap,
        button: true,
        color: SereneColors.surface,
        minHeight: r(SereneSizes.navPillH),
        padding: EdgeInsets.fromLTRB(r(12), r(8), r(20), r(8)),
        child: Row(children: [
          Container(
            width: r(SereneSizes.navPillDisc),
            height: r(SereneSizes.navPillDisc),
            alignment: Alignment.center,
            decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface2),
            child: sereneGlyph(icon, size: isDesktop ? px(18) : r(SereneSizes.rowIcon), color: SereneColors.ink),
          ),
          SizedBox(width: r(14)),
          Expanded(child: _RowText(title, subtitle, subtitleWidget, subtitleGap: 2, pill: true)),
          if (trailing != null) ...[SizedBox(width: r(14)), trailing!],
          if (chevron) ...[SizedBox(width: r(10)), chev],
        ]),
      );
    }
    // List pill with a round cover or badge (`.row.pilled`).
    return PressableSurface(
      onTap: onTap,
      button: true,
      color: SereneColors.surface,
      padding: EdgeInsets.fromLTRB(leading != null ? r(8) : r(20), r(8), r(20), r(8)),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: r(SereneSizes.rowH) - r(16)),
        child: Row(children: [
          if (leading != null) ...[leading!, SizedBox(width: r(14))],
          Expanded(child: _RowText(title, subtitle, subtitleWidget)),
          if (trailing != null) ...[SizedBox(width: r(14)), trailing!],
          if (chevron) ...[SizedBox(width: r(10)), chev],
        ]),
      ),
    );
  }
}

/// Second line for source rows: a coloured dot with each count, "3 working · 1 slow · 1 down".
/// Drawn as one line of text (the dot is the "●" character in the health colour), like
/// the Settings mockup.
class HealthLine extends StatelessWidget {
  const HealthLine({super.key, required this.parts});
  final List<(SourceHealth, String)> parts;
  @override
  Widget build(BuildContext context) => Text.rich(
        TextSpan(style: SereneType.meta, children: [
          for (var i = 0; i < parts.length; i++) ...[
            if (i > 0) const TextSpan(text: ' · '),
            WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: EdgeInsets.only(right: SereneFit.realDp(context, 3)), child: Container(width: SereneFit.realDp(context, 8), height: SereneFit.realDp(context, 8), decoration: BoxDecoration(shape: BoxShape.circle, color: HealthDot.colorOf(parts[i].$1))))),
            TextSpan(text: ' ${parts[i].$2}'),
          ],
        ]),
      );
}

/// A line of small text with an icon on the left: the privacy and fallback notes under
/// a group ("Your library lives in your own Supabase project...").
class SettingsNote extends StatelessWidget {
  const SettingsNote({super.key, required this.icon, required this.text, this.padding});
  final Object icon;
  final String text;

  /// Defaults to 20 dp each side.
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding ?? EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 20)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: EdgeInsets.only(top: SereneFit.realDp(context, 1)), child: sereneGlyph(icon, size: SereneFit.realDp(context, 20), color: SereneColors.ink2)),
          SizedBox(width: SereneFit.realDp(context, 10)),
          Expanded(child: Text(text, style: SereneType.meta)),
        ]),
      );
}

/// Block pill holding a slider: title, value on the right, slider, optional foot line.
/// Settings > Playback balance, Alarm volume, Downloads storage limit and data cap.
///
/// * Plain: title, bold [valueLabel], slider, then [startLabel] / [endLabel] (text) or
///   [footStart] / [footEnd] (rich) under it.
/// * [used] makes it a limit slider (cap plus amber used share); [compact] is the
///   Downloads page spacing.
/// * [inlineLabels] puts [startLabel] and [endLabel] left and right of the slider
///   (balance: "L" and "R"); [centerMark] adds the centre tick; [valueMuted] shows the
///   value in the small grey style ("Centre").
class SliderRow extends StatelessWidget {
  const SliderRow({
    super.key,
    required this.title,
    required this.valueLabel,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.startLabel,
    this.endLabel,
    this.onChangeEnd,
    this.used,
    this.compact = false,
    this.inlineLabels = false,
    this.centerMark = false,
    this.valueMuted = false,
    this.footStart,
    this.footEnd,
  });
  final String title;
  final String valueLabel;
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final String? startLabel;
  final String? endLabel;
  final double? used;
  final bool compact;
  final bool inlineLabels;
  final bool centerMark;
  final bool valueMuted;
  final Widget? footStart;
  final Widget? footEnd;

  @override
  Widget build(BuildContext context) {
    double r(double v) => SereneFit.realDp(context, v);
    final edge = (r(44) - r(SereneSizes.sliderTrack)) / 2;
    final slider = SereneSlider(value: value, min: min, max: max, divisions: divisions, onChanged: onChanged, onChangeEnd: onChangeEnd, used: used, centerMark: centerMark, semanticLabel: title, semanticValue: valueLabel);
    final hasFoot = !inlineLabels && (startLabel != null || endLabel != null || footStart != null || footEnd != null);
    final padding = EdgeInsets.fromLTRB(r(20), r(compact ? 12 : 16), r(20), r(compact ? 12 : 16));
    final gap = r(8) - edge < 0 ? 0.0 : r(8) - edge;
    final footGap = r(4);
    final labelStyle = SereneType.meta.copyWith(fontWeight: FontWeight.w700).tabular;
    return Container(
      padding: hasFoot || inlineLabels ? padding : padding.copyWith(bottom: math.max(0.0, padding.bottom - edge)),
      decoration: isDesktop ? BoxDecoration(color: PcColors.panel, borderRadius: PcRadius.group) : BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: Column(children: [
        // The slider below already speaks the title and the value.
        ExcludeSemantics(
          child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            Expanded(child: _Line(title, isDesktop ? PcType.row : SereneType.row)),
            _Line(valueLabel, (isDesktop ? PcType.cell : valueMuted ? SereneType.meta : SereneType.value).tabular),
          ]),
        ),
        SizedBox(height: gap),
        if (inlineLabels)
          Row(children: [
            if (startLabel != null) ...[Text(startLabel!, style: labelStyle), SizedBox(width: r(12))],
            Expanded(child: slider),
            if (endLabel != null) ...[SizedBox(width: r(12)), Text(endLabel!, style: labelStyle)],
          ])
        else
          slider,
        if (hasFoot) ...[
          SizedBox(height: footGap),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Flexible(child: footStart ?? Text(startLabel ?? '', style: SereneType.meta.tabular)),
            Flexible(child: footEnd ?? Text(endLabel ?? '', style: SereneType.meta.tabular, textAlign: TextAlign.right)),
          ]),
        ],
      ]),
    );
  }
}

/// Segmented choice inside a block with a title line above it. Quality choices
/// (Wi-Fi, mobile data) and "Download over".
///
/// With [icon] the title is the small line with an icon (Playback: Wi-Fi, Mobile data,
/// Download quality); without it, a [GroupLabel]. [compact] is the Playback / Downloads
/// spacing and a 76 px thumb; [background] changes the track colour (surface2 inside a sheet).
class ChoiceRow extends StatelessWidget {
  const ChoiceRow({super.key, required this.title, this.subtitle, required this.options, required this.selected, required this.onChanged, this.icon, this.compact = false, this._background, this.segHeight, this.titleTop});
  final String title;
  final String? subtitle;
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;

  /// A [SereneIconData] (or an old Material [IconData]): switches the title to the icon line.
  final Object? icon;
  final bool compact;
  final Color? _background;
  Color get background => _background ?? SereneColors.surface;

  /// Drawn height of each choice in layout units; defaults to 40 real dp (36 when [compact]).
  /// Each choice still has a touch area of at least 48 real dp.
  final double? segHeight;

  /// Overrides the space above the title when it is a [GroupLabel] (dp).
  final double? titleTop;
  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      final lead = pcGlyph(icon);
      return PcGroup(children: [
        Container(
          constraints: BoxConstraints(minHeight: px(56)),
          padding: EdgeInsets.symmetric(horizontal: px(16), vertical: px(8)),
          child: Row(children: [
            if (lead != null) ...[SereneIcon(lead, size: px(18), color: SereneColors.ink), SizedBox(width: px(14))],
            Expanded(child: _RowText(title, subtitle, null)),
            SizedBox(width: px(14)),
            PcDropdown<int>(name: title, options: [for (final (i, o) in options.indexed) (i, o)], value: selected, onChanged: onChanged),
          ]),
        ),
      ]);
    }
    final h = segHeight ?? SereneFit.realDp(context, compact ? SereneSizes.segH - 4 : SereneSizes.segH);
    double r(double v) => SereneFit.realDp(context, v);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (icon != null)
        Padding(
          padding: EdgeInsets.only(left: r(20), bottom: r(8)),
          child: Row(children: [
            sereneGlyph(icon, size: r(18), color: SereneColors.ink2),
            SizedBox(width: r(8)),
            _Line(title, SereneType.meta),
          ]),
        )
      else if (title.isNotEmpty)
        GroupLabel(title, compact: compact, top: titleTop),
      if (subtitle != null) Padding(padding: EdgeInsets.only(left: r(20), bottom: r(8)), child: Text(subtitle!, style: SereneType.meta)),
      _Seg(options: options, selected: selected, onChanged: onChanged, height: h, background: background),
    ]);
  }
}

/// `.seg`: pill track (8 px padding, 4 px gap) with a pill thumb.
class _Seg extends StatelessWidget {
  const _Seg({required this.options, required this.selected, required this.onChanged, required this.height, required this.background});
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;
  final double height;
  final Color background;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 4)),
        decoration: BoxDecoration(color: background, borderRadius: SereneRadii.pill),
        // Labels are one line (they shrink to fit), so every choice has the same height (a min height each).
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) SizedBox(width: SereneFit.realDp(context, 4)),
            Expanded(
              child: SerenePressable(
                scale: false,
                semanticLabel: options[i],
                selected: i == selected,
                pressedColor: SereneColors.fill,
                // Every choice is a tap target: the track is at least 48 real dp high.
                touchMinHeight: math.max(height + 2 * SereneFit.realDp(context, 4), SereneFit.minTapOf(context)),
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: SereneMotion.quick,
                  constraints: BoxConstraints(minHeight: height),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: i == selected ? SereneColors.strong : SereneColors.transparent, borderRadius: SereneRadii.pill),
                  padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 8)),
                  child: SereneFitLabel(options[i],
                      style: i == selected ? SereneType.chipOn : SereneType.chip.copyWith(color: SereneColors.ink2)),
                ),
              ),
            ),
          ],
        ]),
      );
}
