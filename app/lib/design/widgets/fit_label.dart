import 'package:flutter/material.dart';

/// A button, chip, segment, pill, tag, text link or nav label: one line, never wrapped,
/// never ellipsed and never cut off. When the width the parent allows is smaller than the
/// text, the text scales down as far as it needs to so the WHOLE label shows.
///
/// [warnBelow] (70% by default) is only a warning level: a label that needs less than that
/// fraction of the unscaled design size is still drawn whole, but a debug message names it
/// (and it is added to [floorWarnings]) so the owner can use shorter wording.
///
/// It never changes the size of what holds it:
/// * With no width limit (a scrolling row, an intrinsic button) it is a plain one-line
///   `Text`, so the button keeps sizing to its content.
/// * With a width limit that is too small, it fills that width and keeps the height of
///   the unscaled line, so the parent's height does not move.
///
/// The screen-reader label is always the full text. Text style comes from [style] merged
/// over the ambient `DefaultTextStyle`.
class SereneFitLabel extends StatelessWidget {
  const SereneFitLabel(this.text, {super.key, this.style, this.warnBelow = 0.7, this.textAlign = TextAlign.center});
  final String text;
  final TextStyle? style;

  /// Warn (debug only) when the label needs to be smaller than this fraction of the
  /// unscaled design size. It still fits.
  final double warnBelow;
  final TextAlign textAlign;

  /// Labels that needed less than [warnBelow] of the base size (debug builds and tests only).
  @visibleForTesting
  static final List<String> floorWarnings = [];

  /// The factor (of the current font size) a one-line [text] needs to fit [maxWidth]: 1 when it
  /// already fits.
  static ({double scale, double naturalWidth, double naturalHeight}) measure(
    String text,
    TextStyle style,
    TextScaler scaler,
    TextDirection dir,
    double maxWidth,
  ) {
    double widthAt(double f, {bool height = false}) {
      final s = style.fontSize == null ? style : style.copyWith(fontSize: style.fontSize! * f);
      final p = TextPainter(text: TextSpan(text: text, style: s), textDirection: dir, textScaler: scaler, maxLines: 1)..layout();
      final v = height ? p.height : p.width;
      p.dispose();
      return v;
    }

    final w = widthAt(1);
    final h = widthAt(1, height: true);
    if (w <= maxWidth + 0.01) return (scale: 1.0, naturalWidth: w, naturalHeight: h);
    var f = (maxWidth / w * 0.995).clamp(0.02, 1.0);
    // Letter spacing and hinting do not scale evenly: look again and nudge until it fits.
    for (var i = 0; i < 4; i++) {
      final w2 = widthAt(f);
      if (w2 <= maxWidth + 0.01) break;
      f = (f * maxWidth / w2 * 0.99).clamp(0.02, 1.0);
    }
    return (scale: f, naturalWidth: w, naturalHeight: h);
  }

  @override
  Widget build(BuildContext context) {
    final base = DefaultTextStyle.of(context).style.merge(style);
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    final align = switch (textAlign) {
      TextAlign.center => Alignment.center,
      TextAlign.end || TextAlign.right => AlignmentDirectional.centerEnd,
      _ => AlignmentDirectional.centerStart,
    };
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: LayoutBuilder(builder: (context, c) {
        Widget plain(TextStyle s) => Text(text, maxLines: 1, softWrap: false, overflow: TextOverflow.visible, textAlign: textAlign, style: s);
        if (!c.hasBoundedWidth) return plain(base);
        final m = measure(text, base, scaler, dir, c.maxWidth);
        if (m.scale >= 1) return plain(base);
        // Fraction of the UNSCALED design size that is left.
        final textScale = base.fontSize == null || base.fontSize == 0 ? 1.0 : scaler.scale(base.fontSize!) / base.fontSize!;
        if (m.scale * textScale < warnBelow) {
          assert(() {
            floorWarnings.add(text);
            debugPrint('SereneFitLabel: "$text" needs ${(m.scale * textScale * 100).round()}% of the base size to fit ${c.maxWidth.toStringAsFixed(1)} dp (under ${(warnBelow * 100).round()}%); use shorter wording.');
            return true;
          }());
        }
        final small = base.copyWith(fontSize: base.fontSize == null ? null : base.fontSize! * m.scale);
        // The box keeps the unscaled line height, so the parent's height does not move.
        return SizedBox(
          width: c.maxWidth,
          height: m.naturalHeight.clamp(0.0, c.maxHeight),
          child: Align(alignment: align, child: plain(small)),
        );
      }),
    );
  }
}
