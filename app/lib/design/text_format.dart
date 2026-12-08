// Steady-width numbers and natural times and counts (design/MOTION.md section 10).
import 'package:flutter/painting.dart';

/// `style.tabular`: the same style with steady-width figures (#154), so "1:11" and
/// "1:48" take the same space and a counting timer never wobbles. Use it on every
/// time, count, timer and stat. Safe to call twice.
extension SereneTabular on TextStyle {
  TextStyle get tabular {
    final existing = fontFeatures ?? const <FontFeature>[];
    if (existing.any((f) => f.feature == 'tnum')) return this;
    return copyWith(fontFeatures: [...existing, const FontFeature.tabularFigures()]);
  }
}

/// A track time the natural way (#158): "3:07", never "03:07"; hours only when
/// needed ("1:02:03"). Negative durations show as "0:00"; seconds are cut, not rounded,
/// so a timer never runs ahead of the clock.
String sereneDuration(Duration d) {
  final total = d.isNegative ? 0 : d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// A playlist or album length (#158): "1 h 12 min", "45 min", "2 h". Rounded to the
/// nearest minute; anything under a minute (but not nothing) shows as "1 min".
String sereneLength(Duration d) {
  if (d.isNegative || d == Duration.zero) return '0 min';
  var minutes = (d.inSeconds / 60).round();
  if (minutes < 1) minutes = 1;
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m min';
  if (m == 0) return '$h h';
  return '$h h $m min';
}

/// A count with its noun (#158): `sereneCount(1, 'song')` is "1 song",
/// `sereneCount(12, 'song')` is "12 songs". Pass [plural] for odd nouns
/// (`sereneCount(2, 'album', 'albums')`, `sereneCount(3, 'library', 'libraries')`).
String sereneCount(int n, String singular, [String? plural]) => '$n ${n == 1 ? singular : (plural ?? '${singular}s')}';
