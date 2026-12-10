/// A title on up to [maxLines] lines that never breaks inside a word. Flutter splits a word that
/// is wider than the line ("MamGobhoz / i"); this measures the longest word first and, when it
/// does not fit, shrinks the text until it does (down to [minScale] of the size, like
/// SereneFitLabel). A word that still does not fit then is cut with "..." on one line, never
/// across two.
library;

import 'package:flutter/material.dart';

class WordSafeTitle extends StatelessWidget {
  const WordSafeTitle(this.text, {super.key, required this.style, this.maxLines = 2, this.textAlign = TextAlign.start, this.minScale = 0.7});
  final String text;
  final TextStyle style;
  final int maxLines;
  final TextAlign textAlign;
  final double minScale;

  /// The factor (at most 1) the font must shrink by so the longest word of [text] fits
  /// [maxWidth]; below [minScale] it returns null (the word cannot be fitted by shrinking).
  static double? fitFactor(String text, TextStyle style, TextScaler scaler, TextDirection dir, double maxWidth, {double minScale = 0.7}) {
    var widest = 0.0;
    for (final w in text.split(RegExp(r'\s+'))) {
      if (w.isEmpty) continue;
      final p = TextPainter(text: TextSpan(text: w, style: style), textDirection: dir, textScaler: scaler, maxLines: 1)..layout();
      if (p.width > widest) widest = p.width;
      p.dispose();
    }
    if (widest <= maxWidth || widest == 0) return 1;
    final f = (maxWidth / widest) * 0.98;
    return f < minScale ? null : f;
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final scaler = MediaQuery.textScalerOf(context);
        final dir = Directionality.of(context);
        final f = c.maxWidth.isFinite ? fitFactor(text, style, scaler, dir, c.maxWidth, minScale: minScale) : 1.0;
        if (f == null) {
          // Cannot be fitted by shrinking: one line, the end cut off, no break inside the word.
          return Text(text, maxLines: 1, softWrap: false, overflow: TextOverflow.ellipsis, textAlign: textAlign, style: style.copyWith(fontSize: style.fontSize == null ? null : style.fontSize! * minScale));
        }
        return Text(
          text,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          textAlign: textAlign,
          style: f == 1 || style.fontSize == null ? style : style.copyWith(fontSize: style.fontSize! * f),
        );
      });
}
