import 'package:flutter/material.dart';
import 'dart:math' as math;

import '../fit.dart';
import '../glyph.dart';
import '../icons.dart';
import '../tokens.dart';
import 'buttons.dart';
import 'marks.dart';

/// Plain Inter style at a mockup px size with no line height ("normal"), for the
/// spots where the mockup sets `font: 400 38px "Inter"` without a line height.
TextStyle _plain(double px, Color color, {FontWeight weight = FontWeight.w400}) =>
    TextStyle(fontFamily: SereneType.family, fontSize: dp(px), fontWeight: weight, color: color);

/// Switch: 104 x 60 px pill, 48 px knob; amber with a dark knob when on.
class SereneSwitch extends StatelessWidget {
  const SereneSwitch({super.key, required this.value, required this.onChanged});
  final bool value;
  final ValueChanged<bool>? onChanged;
  @override
  Widget build(BuildContext context) => Semantics(
        toggled: value,
        child: GestureDetector(
          onTap: onChanged == null ? null : () => onChanged!(!value),
          behavior: HitTestBehavior.opaque,
          child: AnimatedContainer(
            duration: SereneMotion.quick,
            curve: SereneMotion.expoOut,
            width: SereneSpace.switchW,
            height: SereneSpace.switchH,
            padding: EdgeInsets.all(dp(6)),
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            // rgba(244,241,234,.18) off, amber on.
            decoration: BoxDecoration(color: value ? SereneColors.amber : SereneColors.ringTrack, borderRadius: BorderRadius.circular(SereneSpace.switchH / 2)),
            child: Container(
              width: SereneSpace.switchKnob,
              height: SereneSpace.switchKnob,
              decoration: BoxDecoration(shape: BoxShape.circle, color: value ? SereneColors.ground : SereneColors.ink),
            ),
          ),
        ),
      );
}

/// Slider: 14 px pill track, 48 px ink knob centred on the value (the knob may hang
/// over either end, as in the mockup).
///
/// Three looks, all from board 02:
/// * default: amber fill up to the knob (volume, alarm volume).
/// * [used] set: a limit slider. A pale cap runs to the knob and amber shows what is
///   used (Downloads storage limit and monthly data cap).
/// * [centerMark]: no fill, a small tick at the middle (left / right balance).
///
/// The widget is 48 px high so the knob is easy to grab; the track sits in its middle.
class SereneSlider extends StatelessWidget {
  const SereneSlider({super.key, required this.value, required this.onChanged, this.min = 0, this.max = 1, this.divisions, this.onChangeEnd, this.used, this.centerMark = false});
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;

  /// Limit sliders: share (0 to 1 of the whole track) drawn in amber.
  final double? used;

  /// Balance slider: draws the centre tick and no amber fill.
  final bool centerMark;

  /// Height of the whole slider box (the knob).
  static double get boxHeight => SereneSpace.sliderKnob;

  /// Track height inside it.
  static double get trackHeight => SereneSpace.sliderTrack;

  double _fraction(double v) => max == min ? 0 : ((v - min) / (max - min)).clamp(0.0, 1.0);

  double _valueAt(double dx, double width) {
    var f = (dx / width).clamp(0.0, 1.0);
    if (divisions != null && divisions! > 0) f = (f * divisions!).round() / divisions!;
    return min + f * (max - min);
  }

  @override
  Widget build(BuildContext context) {
    final f = _fraction(value);
    return Semantics(
      slider: true,
      value: value.toStringAsFixed(2),
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        final trackTop = (boxHeight - trackHeight) / 2;
        final radius = BorderRadius.circular(trackHeight / 2);
        Widget bar(double width, Color color) => Positioned(left: 0, top: trackTop, width: width, height: trackHeight, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: radius)));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: onChanged == null ? null : (d) => onChanged!(_valueAt(d.localPosition.dx, w)),
          onTapUp: onChangeEnd == null ? null : (d) => onChangeEnd!(_valueAt(d.localPosition.dx, w)),
          onHorizontalDragUpdate: onChanged == null ? null : (d) => onChanged!(_valueAt(d.localPosition.dx, w)),
          onHorizontalDragEnd: onChangeEnd == null ? null : (_) => onChangeEnd!(value),
          child: SizedBox(
            height: boxHeight,
            width: double.infinity,
            child: Stack(clipBehavior: Clip.none, children: [
              bar(w, SereneColors.track),
              if (used != null) ...[
                // rgba(244,241,234,.34): the cap that shows the limit.
                bar(w * f, SereneColors.sliderCap),
                bar(w * used!.clamp(0.0, 1.0), SereneColors.amber),
              ] else if (!centerMark)
                bar(w * f, SereneColors.amber),
              if (centerMark)
                Positioned(
                  left: w / 2 - dp(3),
                  top: trackTop + trackHeight / 2 - dp(33),
                  width: dp(6),
                  height: dp(66),
                  child: DecoratedBox(decoration: BoxDecoration(color: SereneColors.outlineStrong, borderRadius: BorderRadius.circular(dp(3)))),
                ),
              Positioned(
                left: w * f - SereneSpace.sliderKnob / 2,
                top: 0,
                width: SereneSpace.sliderKnob,
                height: SereneSpace.sliderKnob,
                child: const DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.ink)),
              ),
            ]),
          ),
        );
      }),
    );
  }
}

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
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(dp(44), top ?? dp(compact ? 26 : 36), 0, bottom ?? dp(compact ? 10 : 14)),
        child: _Line(text, bold ? SereneType.meta.copyWith(color: SereneColors.ink, fontWeight: FontWeight.w700) : SereneType.meta, 29 * 1.3),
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
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.symmetric(vertical: flush ? 0 : dp(10)),
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
        child: Column(children: [
          // The hairline is drawn over the top 2 px of the row (an inset shadow in the
          // mockup), so it adds no height.
          for (var i = 0; i < children.length; i++)
            i == 0
                ? children[i]
                : Stack(children: [
                    children[i],
                    Positioned(left: 0, right: 0, top: 0, height: dp(2), child: const IgnorePointer(child: ColoredBox(color: SereneColors.line))),
                  ]),
        ]),
      );
}

/// Text whose line box is the exact CSS height ([px], mockup pixels). Flutter rounds a
/// line with a height multiplier up to a whole dp (45.9 px instead of 45 for the 36 px row
/// text), which would add a pixel to every row.
class _Line extends StatelessWidget {
  const _Line(this.text, this.style, this.px);
  final String text;
  final TextStyle style;
  final double? px;
  @override
  Widget build(BuildContext context) => px == null ? Text(text, style: style) : SizedBox(height: dp(px!), child: Text(text, style: style));
}

class _RowText extends StatelessWidget {
  const _RowText(this.title, this.subtitle, this.subtitleWidget, {this.titleStyle, this.subtitleGap = 2, this.pill = false});
  final String title;
  final String? subtitle;
  final Widget? subtitleWidget;
  final TextStyle? titleStyle;
  final double subtitleGap;

  /// Settings home pill: Chrome "normal" line height (1.21) for both lines.
  final bool pill;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        _Line(title, titleStyle ?? SereneType.row, pill ? 38 * 1.2099 : (titleStyle == null ? 45 : null)),
        if (subtitleWidget != null) Padding(padding: EdgeInsets.only(top: dp(subtitleGap)), child: subtitleWidget)
        else if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(subtitleGap)), child: pill ? _Line(subtitle!, _plain(29, SereneColors.ink2), 29 * 1.2099) : _Line(subtitle!, SereneType.meta, 29 * 1.3)),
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
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        child: Container(
          constraints: BoxConstraints(minHeight: math.max(dp(compact ? 96 : 110), SereneFit.minTapOf(context))),
          padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(compact ? 14 : 22)),
          child: Row(children: [
            if (icon != null) ...[sereneGlyph(icon, size: dp(48), color: SereneColors.ink), SizedBox(width: dp(28))],
            Expanded(child: _RowText(title, subtitle, null)),
            SizedBox(width: dp(28)),
            SereneSwitch(value: value, onChanged: onChanged),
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
    final chev = SereneIcon(SereneIcons.chevronRight, size: dp(40), color: SereneColors.ink3);
    if (grouped) {
      final lead = leading ?? (icon != null ? sereneGlyph(icon, size: dp(48), color: SereneColors.ink) : null);
      return PressableSurface(
        onTap: onTap,
        borderRadius: SereneRadii.group,
        pressed: SereneColors.surface2,
        padding: EdgeInsets.symmetric(horizontal: dp(44), vertical: dp(compact ? 14 : 22)),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: math.max(dp(compact ? 96 - 28 : 110 - 44), SereneFit.minTapOf(context) - dp(compact ? 28 : 44))),
          child: Row(children: [
            if (lead != null) ...[lead, SizedBox(width: dp(28))],
            Expanded(child: _RowText(title, subtitle, subtitleWidget)),
            if (trailing != null) ...[SizedBox(width: dp(28)), trailing!],
            if (chevron) ...[SizedBox(width: dp(28)), chev],
          ]),
        ),
      );
    }
    if (leading == null && icon != null) {
      // Settings home category pill.
      return PressableSurface(
        onTap: onTap,
        color: SereneColors.surface,
        height: dp(150),
        padding: EdgeInsets.fromLTRB(dp(24), 0, dp(40), 0),
        child: Row(children: [
          Container(
            width: dp(104),
            height: dp(104),
            alignment: Alignment.center,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface2),
            child: sereneGlyph(icon, size: dp(50), color: SereneColors.ink),
          ),
          SizedBox(width: dp(30)),
          Expanded(child: _RowText(title, subtitle, subtitleWidget, titleStyle: _plain(38, SereneColors.ink), subtitleGap: 6, pill: true)),
          if (trailing != null) ...[SizedBox(width: dp(30)), trailing!],
          if (chevron) ...[SizedBox(width: dp(30)), chev],
        ]),
      );
    }
    // List pill with a round cover or badge (`.row.pilled`).
    return PressableSurface(
      onTap: onTap,
      color: SereneColors.surface,
      padding: EdgeInsets.fromLTRB(leading != null ? dp(12) : dp(40), dp(12), dp(40), dp(12)),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: math.max(dp(96), SereneFit.minTapOf(context) - dp(24))),
        child: Row(children: [
          if (leading != null) ...[leading!, SizedBox(width: dp(28))],
          Expanded(child: _RowText(title, subtitle, subtitleWidget)),
          if (trailing != null) ...[SizedBox(width: dp(28)), trailing!],
          if (chevron) ...[SizedBox(width: dp(28)), chev],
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
            WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: EdgeInsets.only(right: dp(5)), child: Container(width: dp(12), height: dp(12), decoration: BoxDecoration(shape: BoxShape.circle, color: HealthDot.colorOf(parts[i].$1))))),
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

  /// Defaults to 44 px each side.
  final EdgeInsetsGeometry? padding;
  @override
  Widget build(BuildContext context) => Padding(
        padding: padding ?? EdgeInsets.symmetric(horizontal: dp(44)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: EdgeInsets.only(top: dp(2)), child: sereneGlyph(icon, size: dp(36), color: SereneColors.ink2)),
          SizedBox(width: dp(20)),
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
    // The slider box is 48 px high with its 14 px track in the middle, 17 px each side;
    // the mockup's margins are measured to the track, so take those 17 px off.
    const edge = 17.0;
    final slider = SereneSlider(value: value, min: min, max: max, divisions: divisions, onChanged: onChanged, onChangeEnd: onChangeEnd, used: used, centerMark: centerMark);
    final hasFoot = !inlineLabels && (startLabel != null || endLabel != null || footStart != null || footEnd != null);
    final EdgeInsets padding;
    final double gap;
    if (inlineLabels) {
      // The label row is about 36 px high; the slider box is 48, so 6 px less each side.
      padding = EdgeInsets.fromLTRB(dp(48), dp(22), dp(48), dp(24));
      gap = 24;
    } else if (compact) {
      padding = EdgeInsets.fromLTRB(dp(48), dp(22), dp(48), dp(24));
      gap = 32 - edge;
    } else {
      padding = EdgeInsets.fromLTRB(dp(48), dp(30), dp(48), dp(32));
      gap = 40 - edge;
    }
    final footGap = (compact ? 26 : 34) - edge;
    final labelStyle = _plain(30, SereneColors.ink2, weight: FontWeight.w700);
    return Container(
      padding: hasFoot || inlineLabels ? padding : padding.copyWith(bottom: padding.bottom - dp(edge)),
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.group),
      child: Column(children: [
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: _Line(title, SereneType.row, 45)),
          _Line(valueLabel, valueMuted ? SereneType.meta : SereneType.value, valueMuted ? 29 * 1.3 : 48),
        ]),
        SizedBox(height: dp(gap)),
        if (inlineLabels)
          Row(children: [
            if (startLabel != null) ...[Text(startLabel!, style: labelStyle), SizedBox(width: dp(30))],
            Expanded(child: slider),
            if (endLabel != null) ...[SizedBox(width: dp(30)), Text(endLabel!, style: labelStyle)],
          ])
        else
          slider,
        if (hasFoot) ...[
          SizedBox(height: dp(footGap)),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            footStart ?? Text(startLabel ?? '', style: SereneType.meta),
            footEnd ?? Text(endLabel ?? '', style: SereneType.meta),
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
  const ChoiceRow({super.key, required this.title, this.subtitle, required this.options, required this.selected, required this.onChanged, this.icon, this.compact = false, this.background = SereneColors.surface, this.segHeight, this.titleTop});
  final String title;
  final String? subtitle;
  final List<String> options;
  final int selected;
  final ValueChanged<int> onChanged;

  /// A [SereneIconData] (or an old Material [IconData]): switches the title to the icon line.
  final Object? icon;
  final bool compact;
  final Color background;

  /// Height of each choice in px/2.7 dp; defaults to 84 px, or 76 px when [compact].
  final double? segHeight;

  /// Overrides the space above the title when it is a [GroupLabel] (dp).
  final double? titleTop;
  @override
  Widget build(BuildContext context) {
    final h = segHeight ?? dp(compact ? 76 : 84);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      if (icon != null)
        Padding(
          padding: EdgeInsets.only(left: dp(44), bottom: dp(8)),
          child: Row(children: [
            sereneGlyph(icon, size: dp(32), color: SereneColors.ink2),
            SizedBox(width: dp(14)),
            _Line(title, SereneType.meta, 29 * 1.3),
          ]),
        )
      else if (title.isNotEmpty)
        GroupLabel(title, compact: compact, top: titleTop),
      if (subtitle != null) Padding(padding: EdgeInsets.only(left: dp(44), bottom: dp(8)), child: Text(subtitle!, style: SereneType.meta)),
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
        padding: EdgeInsets.all(dp(8)),
        decoration: BoxDecoration(color: background, borderRadius: SereneRadii.pill),
        child: Row(children: [
          for (var i = 0; i < options.length; i++) ...[
            if (i > 0) SizedBox(width: dp(4)),
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: SereneMotion.quick,
                  height: height,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: i == selected ? SereneColors.ink : SereneColors.transparent, borderRadius: SereneRadii.pill),
                  child: Text(options[i],
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: i == selected ? SereneType.chipOn : SereneType.chip.copyWith(color: SereneColors.ink2)),
                ),
              ),
            ),
          ],
        ]),
      );
}
