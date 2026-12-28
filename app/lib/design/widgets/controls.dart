import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/desktop/desktop.dart';
import '../desktop/pc_kit.dart';
import '../fit.dart';
import '../haptics.dart';
import '../text_format.dart';
import '../../core/themes/theme_package.dart' show ThemeArt, ThemeCue;
import '../theme/effects.dart';
import '../theme/theme_art.dart';
import '../tokens.dart';
import 'fit_label.dart';

// The three Serene controls with their movement (design/MOTION.md section 6, #127,
// #128, #130). Every one vibrates with SereneHaptics only for the user's own touch,
// never when the app changes the value, and follows "remove animations".

/// Fraction 0..1 of [t] that a bump-shaped effect (the switch stretch) uses: 0 at both
/// ends, 1 in the middle.
double _bump(double t) => math.sin(math.pi * t.clamp(0.0, 1.0));

// ---------------------------------------------------------------------------
// Switch
// ---------------------------------------------------------------------------

/// Switch (#127): a pill (SereneSizes.switchW x switchH) with a round knob. While it travels the knob stretches
/// a little wider (about 30% at mid-way) over 200 ms, and the track fades to amber.
/// A toggle vibration goes with the user's tap; a value the app sets by itself moves
/// the knob but never vibrates. At least 48 real dp tall to tap.
///
/// ```dart
/// SereneSwitch(value: on, semanticLabel: 'Fade in', onChanged: (v) => setState(() => on = v))
/// ```
class SereneSwitch extends StatefulWidget {
  const SereneSwitch({super.key, required this.value, required this.onChanged, this.semanticLabel});
  final bool value;

  /// Null makes the switch read-only.
  final ValueChanged<bool>? onChanged;
  final String? semanticLabel;

  /// How much wider the knob gets at the middle of its travel (0.3 = 30%).
  static const double stretch = 0.3;

  @override
  State<SereneSwitch> createState() => _SereneSwitchState();
}

class _SereneSwitchState extends State<SereneSwitch> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: SereneMotion.short, value: widget.value ? 1 : 0);

  @override
  void didUpdateWidget(SereneSwitch old) {
    super.didUpdateWidget(old);
    if (old.value == widget.value) return;
    if (SereneMotion.reduced(context)) {
      _c.value = widget.value ? 1 : 0;
    } else {
      _c.animateTo(widget.value ? 1 : 0, curve: SereneMotion.enter);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _tap() {
    SereneHaptics.toggle();
    widget.onChanged!(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final w = isDesktop ? px(40) : SereneFit.realDp(context, SereneSizes.switchW);
    final h = isDesktop ? px(20) : SereneFit.realDp(context, SereneSizes.switchH);
    final knob = isDesktop ? px(12) : SereneFit.realDp(context, SereneSizes.switchKnob);
    final pad = (h - knob) / 2;
    final tapH = isDesktop ? h : math.max(h, SereneFit.minTapOf(context));
    final enabled = widget.onChanged != null;
    return Semantics(
      container: true,
      toggled: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? _tap : null,
      excludeSemantics: widget.semanticLabel != null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTap: enabled ? _tap : null,
        child: SizedBox(
          width: w,
          height: tapH,
          child: Center(
            child: SizedBox(
              width: w,
              height: h,
              child: AnimatedBuilder(
                animation: _c,
                builder: (context, _) {
                  // The curve is applied by animateTo; _c.value is already eased for position.
                  final t = _c.value;
                  final stretched = knob * (1 + SereneSwitch.stretch * _bump(t));
                  final centre = pad + knob / 2 + t * (w - 2 * pad - knob);
                  return DecoratedBox(
                    decoration: BoxDecoration(color: Color.lerp(SereneColors.ringTrack, SereneColors.on, t.clamp(0.0, 1.0)), borderRadius: BorderRadius.circular(h / 2)),
                    child: Stack(children: [
                      Positioned(
                        left: centre - stretched / 2,
                        top: pad,
                        width: stretched,
                        height: knob,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Color.lerp(SereneColors.ink, SereneColors.ground, t.clamp(0.0, 1.0)),
                            borderRadius: BorderRadius.circular(knob / 2),
                          ),
                        ),
                      ),
                    ]),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Segmented choice
// ---------------------------------------------------------------------------

/// One option of a [SereneSegmented].
class SereneSegment<T> {
  const SereneSegment(this.value, this.label);
  final T value;
  final String label;
}

/// Segmented choice (#128): a surface pill with an ink thumb that slides to the chosen
/// option over 250 ms on the move curve, like the nav pill. A toggle vibration goes with
/// a tap that changes the choice. At least 48 real dp tall.
///
/// ```dart
/// SereneSegmented<Period>(
///   segments: const [SereneSegment(Period.week, 'Week'), SereneSegment(Period.month, 'Month')],
///   selected: period,
///   onChanged: (p) => setState(() => period = p),
/// )
/// ```
class SereneSegmented<T> extends StatelessWidget {
  const SereneSegmented({super.key, required this.segments, required this.selected, required this.onChanged})
      : assert(segments.length > 0);
  final List<SereneSegment<T>> segments;
  final T selected;
  final ValueChanged<T>? onChanged;

  /// How long the thumb slides.
  static const Duration slide = Duration(milliseconds: 250);

  @override
  Widget build(BuildContext context) {
    if (isDesktop) {
      return Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: px(180)),
          child: PcDropdown<T>(width: null, options: [for (final s in segments) (s.value, s.label)], value: selected, onChanged: onChanged),
        ),
      );
    }
    final pad = SereneFit.realDp(context, 4);
    final gap = SereneFit.realDp(context, 2);
    // The drawn thumb is segH (40 real dp); each option's tap area is the whole track,
    // at least 48 real dp high.
    final minThumbH = SereneFit.realDp(context, SereneSizes.segH);
    final minTrackH = math.max(minThumbH + 2 * pad, SereneFit.minTapOf(context));
    final index = math.max(0, segments.indexWhere((s) => s.value == selected));
    final n = segments.length;
    final reduced = SereneMotion.reduced(context);
    return Container(
      decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
      child: LayoutBuilder(builder: (context, c) {
        final segW = (c.maxWidth - 2 * pad - gap * (n - 1)) / n;
        // Labels are one line (they shrink to fit), so the height only follows the line.
        final scaler = MediaQuery.textScalerOf(context);
        var thumbH = minThumbH;
        for (final seg in segments) {
          final p = TextPainter(
            text: TextSpan(text: seg.label, style: SereneType.chipOn),
            textDirection: Directionality.of(context),
            textScaler: scaler,
          )..layout();
          thumbH = math.max(thumbH, p.height + 2 * pad);
          p.dispose();
        }
        final trackH = math.max(thumbH + 2 * pad, minTrackH);
        final thumbTop = (trackH - thumbH) / 2;
        return SizedBox(height: trackH, child: Stack(children: [
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: index.toDouble()),
            duration: reduced ? Duration.zero : slide,
            curve: SereneMotion.move,
            builder: (context, pos, _) => Positioned(
              left: pad + pos * (segW + gap),
              top: thumbTop,
              width: segW,
              height: thumbH,
              child: DecoratedBox(decoration: BoxDecoration(color: SereneColors.strong, borderRadius: SereneRadii.pill)),
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: pad),
            child: Row(children: [
            for (var i = 0; i < n; i++) ...[
              if (i > 0) SizedBox(width: gap),
              SizedBox(
                width: segW,
                height: trackH,
                child: Semantics(
                  button: true,
                  selected: i == index,
                  label: segments[i].label,
                  excludeSemantics: true,
                  onTap: onChanged == null ? null : () => _pick(i, index),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: onChanged == null ? null : () => _pick(i, index),
                    child: Center(
                      child: AnimatedDefaultTextStyle(
                        duration: reduced ? Duration.zero : SereneMotion.short,
                        curve: SereneMotion.enter,
                        textAlign: TextAlign.center,
                        style: i == index ? SereneType.chipOn : SereneType.chip.copyWith(color: SereneColors.ink2),
                        child: Padding(padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 8)), child: SereneFitLabel(segments[i].label)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ]),
          ),
        ]));
      }),
    );
  }

  void _pick(int i, int current) {
    if (i == current) return;
    SereneHaptics.toggle();
    onChanged!(segments[i].value);
  }
}

// ---------------------------------------------------------------------------
// Slider
// ---------------------------------------------------------------------------

/// Slider (#130): a pill track and an ink knob (SereneSizes.sliderKnob) centred on the value (it may
/// hang over either end). **While held** the knob grows by 56/48 and a small ink pill
/// with steady-width figures shows the value above it. With [divisions] every step
/// gives a tick vibration. The touch target is at least 48 real dp tall.
///
/// Three looks, as before:
/// * default: amber fill up to the knob (volume, alarm volume).
/// * [used]: a limit slider. A pale cap runs to the knob and amber shows what is used.
/// * [centerMark]: no fill, a small tick at the middle (balance).
///
/// [onChanged] fires while the finger moves; [onChangeEnd] when it lifts (a plain tap
/// also moves the value and ends at once). The value pill paints above the slider, so
/// leave room (about 40 dp) above it and do not clip it.
///
/// ```dart
/// SereneSlider(
///   value: volume,
///   onChanged: (v) => setState(() => volume = v),
///   onChangeEnd: save,
///   valueLabel: (v) => '${(v * 100).round()}%',
/// )
/// ```
class SereneSlider extends StatefulWidget {
  const SereneSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 1,
    this.divisions,
    this.onChangeEnd,
    this.used,
    this.centerMark = false,
    this.valueLabel,
    this.showValue = true,
    this.semanticLabel,
    this.semanticValue,
  });
  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;

  /// Number of steps between [min] and [max]; the value snaps to them and each new step ticks.
  final int? divisions;

  /// Limit sliders: share (0 to 1 of the whole track) drawn in amber.
  final double? used;

  /// Balance slider: draws the centre tick and no amber fill.
  final bool centerMark;

  /// Text in the pill. Default: a percentage for a 0..1 range, otherwise the rounded value.
  final String Function(double value)? valueLabel;

  /// Show the pill while held. Turn off where the value is already shown next to the slider.
  final bool showValue;

  /// What a screen reader calls the slider ("Volume").
  final String? semanticLabel;

  /// What a screen reader says the value is ("70%", "Centre"). Defaults to the same text
  /// as the pill.
  final String? semanticValue;

  /// Knob size at rest and while held, in mockup px (48 and 56, #130).
  static const double knobPx = 48;
  static const double knobHeldPx = 56;

  @override
  State<SereneSlider> createState() => _SereneSliderState();
}

class _SereneSliderState extends State<SereneSlider> with SingleTickerProviderStateMixin {
  late final AnimationController _held = AnimationController(vsync: this, duration: SereneMotion.fast);
  int? _lastStep;

  @override
  void dispose() {
    _held.dispose();
    super.dispose();
  }

  double _fraction(double v) => widget.max == widget.min ? 0 : ((v - widget.min) / (widget.max - widget.min)).clamp(0.0, 1.0);

  double _valueAt(double dx, double width) {
    var f = width <= 0 ? 0.0 : (dx / width).clamp(0.0, 1.0);
    final d = widget.divisions;
    if (d != null && d > 0) f = (f * d).round() / d;
    return widget.min + f * (widget.max - widget.min);
  }

  void _grab(bool down) {
    if (SereneMotion.reduced(context)) {
      _held.value = down ? 1 : 0;
    } else if (down) {
      _held.animateTo(1, curve: SereneMotion.enter);
    } else {
      _held.animateTo(0, duration: SereneMotion.leaveFor(SereneMotion.fast), curve: SereneMotion.leave);
    }
  }

  void _set(double v) {
    final d = widget.divisions;
    if (d != null && d > 0) {
      final step = (_fraction(v) * d).round();
      if (_lastStep != null && step != _lastStep) SereneHaptics.tick();
      _lastStep = step;
    }
    if (v != widget.value) widget.onChanged?.call(v);
  }

  String _label(double v) {
    final custom = widget.valueLabel;
    if (custom != null) return custom(v);
    final range = widget.max - widget.min;
    if (range <= 1) return '${(_fraction(v) * 100).round()}%';
    return v.round().toString();
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.onChanged != null;
    final f = _fraction(widget.value);
    double r(double v) => SereneFit.realDp(context, v);
    final trackH = isDesktop ? px(4) : r(SereneSizes.sliderTrack);
    final knobRest = isDesktop ? px(16) : r(SereneSizes.sliderKnob);
    final knobHeld = knobRest * SereneSlider.knobHeldPx / SereneSlider.knobPx;
    final boxH = isDesktop ? px(32) : math.max(knobHeld, SereneFit.minTapOf(context));
    final step = widget.divisions != null && widget.divisions! > 0 ? (widget.max - widget.min) / widget.divisions! : (widget.max - widget.min) / 20;
    return Semantics(
      container: true,
      slider: true,
      enabled: enabled,
      label: widget.semanticLabel,
      value: widget.semanticValue ?? _label(widget.value),
      increasedValue: _label((widget.value + step).clamp(widget.min, widget.max)),
      decreasedValue: _label((widget.value - step).clamp(widget.min, widget.max)),
      onIncrease: enabled ? () => widget.onChanged!((widget.value + step).clamp(widget.min, widget.max)) : null,
      onDecrease: enabled ? () => widget.onChanged!((widget.value - step).clamp(widget.min, widget.max)) : null,
      child: LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        final trackTop = (boxH - trackH) / 2;
        final radius = BorderRadius.circular(trackH / 2);
        Widget bar(double width, Color color) => Positioned(left: 0, top: trackTop, width: width, height: trackH, child: DecoratedBox(decoration: BoxDecoration(color: color, borderRadius: radius)));
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragDown: enabled
              ? (_) {
                  _lastStep = widget.divisions == null ? null : (_fraction(widget.value) * widget.divisions!).round();
                  _grab(true);
                }
              : null,
          onHorizontalDragStart: enabled ? (d) => _set(_valueAt(d.localPosition.dx, w)) : null,
          onHorizontalDragUpdate: enabled
              ? (d) {
                  ThemeEffects.instance.cue(ThemeCue.drag);
                  _set(_valueAt(d.localPosition.dx, w));
                }
              : null,
          onHorizontalDragEnd: enabled
              ? (_) {
                  _grab(false);
                  ThemeEffects.instance.cue(ThemeCue.drop);
                  widget.onChangeEnd?.call(widget.value);
                }
              : null,
          onHorizontalDragCancel: enabled ? () => _grab(false) : null,
          onTapUp: enabled
              ? (d) {
                  _lastStep ??= widget.divisions == null ? null : (_fraction(widget.value) * widget.divisions!).round();
                  final v = _valueAt(d.localPosition.dx, w);
                  _set(v);
                  _grab(false);
                  widget.onChangeEnd?.call(v);
                }
              : null,
          child: SizedBox(
            height: boxH,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: _held,
              builder: (context, _) {
                final grow = _held.value;
                final knob = knobRest + (knobHeld - knobRest) * grow;
                final cx = w * f;
                return Stack(clipBehavior: Clip.none, children: [
                  bar(w, SereneColors.track),
                  if (widget.used != null) ...[
                    bar(w * f, SereneColors.sliderCap),
                    bar(w * widget.used!.clamp(0.0, 1.0), SereneColors.on),
                  ] else if (!widget.centerMark)
                    bar(w * f, SereneColors.on),
                  if (widget.centerMark)
                    Positioned(
                      left: w / 2 - r(1.5),
                      top: trackTop + trackH / 2 - r(16),
                      width: r(3),
                      height: r(32),
                      child: DecoratedBox(decoration: BoxDecoration(color: SereneColors.outlineStrong, borderRadius: BorderRadius.circular(r(1.5)))),
                    ),
                  Positioned(
                    left: cx - knob / 2,
                    top: (boxH - knob) / 2,
                    width: knob,
                    height: knob,
                    child: ThemeOr(ThemeArt.thumb, size: knob, own: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.ink))),
                  ),
                  if (widget.showValue && grow > 0)
                    Positioned(
                      left: cx - 80,
                      width: 160,
                      bottom: boxH - ((boxH - knob) / 2) + r(8),
                      // The pill repeats the value the slider already speaks.
                      child: ExcludeSemantics(
                       child: IgnorePointer(
                        child: Opacity(
                          opacity: grow.clamp(0.0, 1.0),
                          child: Transform.translate(
                            offset: Offset(0, (1 - grow) * r(8)),
                            child: Center(child: _ValuePill(_label(widget.value))),
                          ),
                        ),
                       ),
                      ),
                    ),
                ]);
              },
            ),
          ),
        );
      }),
    );
  }
}

/// The small ink pill above a held slider knob. Steady-width figures so it never wobbles.
class _ValuePill extends StatelessWidget {
  const _ValuePill(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Container(
        key: const Key('sliderValuePill'),
        padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 14), vertical: SereneFit.realDp(context, 6)),
        decoration: BoxDecoration(color: SereneColors.ink, borderRadius: isDesktop ? PcRadius.control : SereneRadii.pill),
        child: Text(text, maxLines: 1, style: SereneType.chipOn.copyWith(color: SereneColors.ground).tabular),
      );
}
