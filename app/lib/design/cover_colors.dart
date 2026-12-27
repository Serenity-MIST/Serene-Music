import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

import 'tokens.dart';

/// Colours taken from a real cover image (fix #17): the dark [tint] for the screen
/// (feed it to `SereneScaffold(tint:)`, `SereneColors.tintBg`, `miniTint`), and the
/// artwork's two light colours [accent] / [accent2] (Now Playing glow, Calm blobs).
/// The tint always has the Low Tide tint's lightness (about 20%), so white text on
/// it reads the same as in the mockups whatever the cover. Saturation is held down
/// (#144) and the ink text contrast is checked: the tint is darkened until ink
/// (#F4F1EA) on it reads at 4.5:1 or better (#150), so light covers stay readable.
class SereneCoverColors {
  const SereneCoverColors({required this.tint, required this.accent, required this.accent2});
  final Color tint;
  final Color accent;
  final Color accent2;

  /// The mockup's Low Tide look, for when there is no cover or it can't be read.
  static SereneCoverColors get fallback => SereneCoverColors(tint: SereneColors.tint, accent: SereneColors.amber, accent2: SereneColors.amberLight);

  @override
  bool operator ==(Object other) => other is SereneCoverColors && other.tint == tint && other.accent == accent && other.accent2 == accent2;
  @override
  int get hashCode => Object.hash(tint, accent, accent2);
  @override
  String toString() => 'SereneCoverColors(tint: $tint, accent: $accent, accent2: $accent2)';
}

final Map<Object, Future<SereneCoverColors>> _cache = {};
final Map<Object, SereneCoverColors> _done = {};

/// Size of the tiny copy the colours are read from (#145).
const int sereneCoverReadSize = 64;

/// The colours for [image] if they have already been read, else null. Never starts
/// a read, so it is safe to call in a build (the cover placeholder uses it, #147).
SereneCoverColors? sereneCoverColorsCached(ImageProvider image) => _done[image];

/// Reads [image] (any ImageProvider: network, file, memory) at 64 px and works out
/// its [SereneCoverColors]. The decode is of a tiny copy and the pixel maths runs on
/// another isolate, so no frame is blocked. Cached per image (the in-memory cache
/// that #146 asks for), so calling it on every rebuild is fine. Falls back to
/// [SereneCoverColors.fallback] if the image fails to load.
Future<SereneCoverColors> sereneCoverColors(ImageProvider image) {
  return _cache.putIfAbsent(
      image,
      () => _read(ResizeImage(image, width: sereneCoverReadSize, height: sereneCoverReadSize, policy: ResizeImagePolicy.fit)).then((c) {
            _done[image] = c;
            return c;
          }).catchError((_) {
            _cache.remove(image);
            return SereneCoverColors.fallback;
          }));
}

/// Tests only: pretend [image] was already read.
@visibleForTesting
void debugSeedCoverColors(ImageProvider image, SereneCoverColors colors) {
  _done[image] = colors;
  _cache[image] = Future.value(colors);
}

/// Tests only: forget every cached read.
@visibleForTesting
void debugClearCoverColors() {
  _cache.clear();
  _done.clear();
  debugLastCoverColorsIsolate = null;
}

/// Tests only: the debug name of the isolate the last pixel analysis ran on.
@visibleForTesting
String? debugLastCoverColorsIsolate;

typedef _Analysis = (SereneCoverColors, String?);

_Analysis _analyse(Uint8List px) => (sereneCoverColorsFromRgba(px), Isolate.current.debugName);

// Its own function so the closure holds nothing but the pixels (nothing a
// SendPort can't carry).
Future<_Analysis> _analyseOffMain(Uint8List px) => Isolate.run(() => _analyse(px), debugName: 'serene-cover-colors');

Future<SereneCoverColors> _read(ImageProvider image) async {
  final done = Completer<ui.Image>();
  final stream = image.resolve(ImageConfiguration.empty);
  late final ImageStreamListener l;
  l = ImageStreamListener((info, _) {
    if (!done.isCompleted) done.complete(info.image.clone());
    stream.removeListener(l);
  }, onError: (e, s) {
    if (!done.isCompleted) done.completeError(e, s);
    stream.removeListener(l);
  });
  stream.addListener(l);
  final img = await done.future.timeout(const Duration(seconds: 10));
  try {
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) return SereneCoverColors.fallback;
    final (colors, isolate) = await _analyseOffMain(data.buffer.asUint8List());
    debugLastCoverColorsIsolate = isolate;
    return colors;
  } finally {
    img.dispose();
  }
}

/// The colour maths on raw RGBA bytes (exposed for tests and for callers that
/// already hold pixels).
SereneCoverColors sereneCoverColorsFromRgba(List<int> rgba) {
  const bins = 24;
  final weight = List<double>.filled(bins, 0);
  final satSum = List<double>.filled(bins, 0);
  final light = List<double>.filled(bins, 0); // weight of light, colourful pixels per hue
  final hx = List<double>.filled(bins, 0), hy = List<double>.filled(bins, 0); // mean hue per bin
  final lx = List<double>.filled(bins, 0), ly = List<double>.filled(bins, 0);
  var grey = 0.0, greyL = 0.0, total = 0.0;
  for (var i = 0; i + 3 < rgba.length; i += 4) {
    if (rgba[i + 3] < 128) continue;
    final hsl = HSLColor.fromColor(Color.fromARGB(255, rgba[i], rgba[i + 1], rgba[i + 2]));
    total++;
    final s = hsl.saturation, li = hsl.lightness;
    // Near-grey, near-black and near-white pixels say little about the hue.
    final chroma = s * (1 - (2 * li - 1).abs());
    if (chroma < 0.08) {
      grey++;
      greyL += li;
      continue;
    }
    final b = (hsl.hue / 360 * bins).floor() % bins;
    final a = hsl.hue * math.pi / 180;
    weight[b] += chroma;
    satSum[b] += s * chroma;
    hx[b] += math.cos(a) * chroma;
    hy[b] += math.sin(a) * chroma;
    if (li > 0.45) {
      final w = chroma * li;
      light[b] += w;
      lx[b] += math.cos(a) * w;
      ly[b] += math.sin(a) * w;
    }
  }
  if (total == 0) return SereneCoverColors.fallback;

  double hueOf(double x, double y) => (math.atan2(y, x) * 180 / math.pi + 360) % 360;
  // Smooth neighbouring bins so a hue split across a bin edge still wins.
  double around(List<double> v, int b) => v[b] + 0.5 * (v[(b + 1) % bins] + v[(b + bins - 1) % bins]);

  var best = 0;
  for (var b = 1; b < bins; b++) {
    if (around(weight, b) > around(weight, best)) best = b;
  }
  final colourful = weight.fold<double>(0, (a, b) => a + b);
  // Mostly grey artwork (black and white photos, grey covers): a cool slate tint.
  if (colourful < 0.04 * total) {
    final l = grey == 0 ? 0.5 : greyL / grey;
    final slate = const HSLColor.fromAHSL(1, 210, 0.18, 0.2).toColor();
    final ink = HSLColor.fromAHSL(1, 40, 0.15, (0.55 + l * 0.3).clamp(0.55, 0.85)).toColor();
    return SereneCoverColors(tint: slate, accent: ink, accent2: SereneColors.amberLight);
  }

  final hue = hueOf(hx[best], hy[best]);
  final sat = weight[best] == 0 ? 0.6 : (satSum[best] / weight[best]);
  // Saturation is held down (#144): never grey, never loud.
  final tint = sereneInkSafeTint(HSLColor.fromAHSL(1, hue, sat.clamp(0.3, 0.58), 0.2).toColor());

  // Accents: the two strongest light hues (at least 40 degrees apart); fall back to
  // a lighter version of the main hue.
  final order = List<int>.generate(bins, (i) => i)..sort((a, b) => around(light, b).compareTo(around(light, a)));
  Color accentFor(int b) => HSLColor.fromAHSL(1, hueOf(lx[b], ly[b]), 0.75, 0.66).toColor();
  final hasLight = light[order.first] > 0;
  final accent = hasLight ? accentFor(order.first) : HSLColor.fromAHSL(1, hue, 0.7, 0.62).toColor();
  Color accent2 = HSLColor.fromAHSL(1, hue, 0.55, 0.78).toColor();
  if (hasLight) {
    final h1 = hueOf(lx[order.first], ly[order.first]);
    for (final b in order.skip(1)) {
      if (light[b] <= 0) break;
      final d = (hueOf(lx[b], ly[b]) - h1).abs();
      if (math.min(d, 360 - d) >= 40) {
        accent2 = accentFor(b);
        break;
      }
    }
  }
  return SereneCoverColors(tint: tint, accent: accent, accent2: accent2);
}

/// Contrast ratio (1..21) of two opaque colours, as in WCAG.
double sereneContrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Darkens [tint] (keeping its hue and saturation) until ink text (#F4F1EA) on it
/// reads at [min]:1 or better (#144, #150). A tint that already passes is returned
/// unchanged.
Color sereneInkSafeTint(Color tint, {double min = 4.5}) {
  if (sereneContrast(SereneColors.ink, tint) >= min) return tint;
  final hsl = HSLColor.fromColor(tint);
  var l = hsl.lightness;
  var out = tint;
  while (l > 0 && sereneContrast(SereneColors.ink, out) < min) {
    l = math.max(0.0, l - 0.01);
    out = hsl.withLightness(l).toColor();
  }
  return out;
}
