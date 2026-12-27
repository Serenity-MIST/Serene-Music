import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../core/desktop/desktop.dart';
import 'desktop/pc_scene.dart';

/// The nine made-up covers from the mockups (`.cv-*` in mobile/tokens.css),
/// redrawn as painters so they match a browser render. Everything is a
/// fraction of the box, exactly as the CSS percentages are.
enum SereneCover {
  lowTide(tint: Color(0xFF0F4A55), base: Color(0xFF0E4552), accent: Color(0xFFF2A541), accent2: Color(0xFFF6C27A)), // tint: DESIGN.md value
  lantern(tint: Color(0xFF6B2333), base: Color(0xFF6B2333), accent: Color(0xFFFF9F5A), accent2: Color(0xFFFFC48A)), // darkest strong colour (the end colour #2a0d17 is near black)
  north(tint: Color(0xFF22325A), base: Color(0xFF22325A), accent: Color(0xFFF1E7D2), accent2: Color(0xFFD9C7A2)), // top of the night sky
  bloom(tint: Color(0xFF2F7A4B), base: Color(0xFF2F7A4B), accent: Color(0xFFD7F26A), accent2: Color(0xFF4AA86A)), // darker of the two petal greens
  dust(tint: Color(0xFF7C4F33), base: Color(0xFFD0A77C), accent: Color(0xFFD0A77C), accent2: Color(0xFFE8C9A4)), // dark end of the gradient
  liked(tint: Color(0xFFB5562F), base: Color(0xFFF2A541), accent: Color(0xFFF2A541), accent2: Color(0xFFB5562F)), // dark end of the gradient
  ember(tint: Color(0xFF5A1A12), base: Color(0xFFE0603A), accent: Color(0xFFFFD27A), accent2: Color(0xFFE0603A)), // dark end of the gradient
  mist(tint: Color(0xFF2F3E4F), base: Color(0xFF8AA3B8), accent: Color(0xFF8AA3B8), accent2: Color(0xFFC9D6E0)), // dark end of the gradient
  artist(tint: Color(0xFF0D3139), base: Color(0xFF1A6470), accent: Color(0xFFF6C27A), accent2: Color(0xFF1A6470)); // dark end of the gradient

  const SereneCover({required this.tint, required this.base, required this.accent, required this.accent2});

  /// Dark tone used for the screen tint.
  final Color tint;

  /// Main background colour, for placeholders.
  final Color base;

  /// The two light colours in the artwork (Now Playing glow, Calm blobs).
  final Color accent;
  final Color accent2;
}

/// Paints a cover over the whole rectangle. The caller clips to a circle.
class CoverPainter extends CustomPainter {
  const CoverPainter(this.cover);

  final SereneCover cover;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final box = Offset.zero & size;
    canvas.save();
    canvas.clipRect(box);
    switch (cover) {
      case SereneCover.lowTide:
        _lowTide(canvas, box);
      case SereneCover.lantern:
        _lantern(canvas, box);
      case SereneCover.north:
        _north(canvas, box);
      case SereneCover.bloom:
        _bloom(canvas, box);
      case SereneCover.dust:
        _dust(canvas, box);
      case SereneCover.liked:
        _linear(canvas, box, 135, const [Color(0xFFF2A541), Color(0xFFB5562F)]);
      case SereneCover.ember:
        _ember(canvas, box);
      case SereneCover.mist:
        _mist(canvas, box);
      case SereneCover.artist:
        _artist(canvas, box);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(CoverPainter old) => old.cover != cover;
}

/// A cover clipped to a circle. No shadow: the caller adds it.
class SereneCoverArt extends StatelessWidget {
  const SereneCoverArt(this.cover, {super.key, this.size});

  final SereneCover cover;

  /// Side of the square; null fills the parent.
  final double? size;

  @override
  Widget build(BuildContext context) {
    if (isDesktop) return SizedBox(width: size, height: size, child: ClipOval(child: PcSceneCover(cover)));
    final art = ClipOval(
      child: CustomPaint(painter: CoverPainter(cover), size: Size.square(size ?? 0)),
    );
    if (size == null) return SizedBox.expand(child: ClipOval(child: CustomPaint(painter: CoverPainter(cover))));
    return SizedBox(width: size, height: size, child: art);
  }
}

// ---------------------------------------------------------------------------
// CSS-faithful helpers.

Color _c(int rgb, [double a = 1]) => Color.fromRGBO((rgb >> 16) & 255, (rgb >> 8) & 255, rgb & 255, a);

/// `linear-gradient(<deg>, ...)` over [r]. [stops] are fractions of the CSS
/// gradient line (length |w sin a| + |h cos a|, through the centre). When
/// [repeat] is true the last stop is the period, like repeating-linear-gradient.
void _linear(Canvas canvas, Rect r, double deg, List<Color> colors,
    {List<double>? stops, bool repeat = false, Rect? fill}) {
  final a = deg * math.pi / 180;
  final dx = math.sin(a), dy = -math.cos(a);
  final len = (r.width * math.sin(a)).abs() + (r.height * math.cos(a)).abs();
  final c = r.center;
  final start = Offset(c.dx - dx * len / 2, c.dy - dy * len / 2);
  var st = stops;
  var span = 1.0;
  if (repeat) {
    span = st!.last;
    st = [for (final s in st) s / span];
  }
  final end = Offset(start.dx + dx * len * span, start.dy + dy * len * span);
  final p = Paint()
    ..shader = ui.Gradient.linear(start, end, colors, st, repeat ? TileMode.repeated : TileMode.clamp);
  canvas.drawRect(fill ?? r, p);
}

/// `radial-gradient(circle at fx fy, ...)` with farthest-corner sizing against [r].
void _radial(Canvas canvas, Rect r, double fx, double fy, List<Color> colors, List<double> stops) {
  final cx = r.left + r.width * fx, cy = r.top + r.height * fy;
  final far = math.max(math.max(cx - r.left, r.right - cx), 0.0);
  final farY = math.max(cy - r.top, r.bottom - cy);
  final radius = math.sqrt(far * far + farY * farY);
  canvas.drawRect(
    r,
    Paint()..shader = ui.Gradient.radial(Offset(cx, cy), radius, colors, stops, TileMode.clamp),
  );
}

/// Same RGB with alpha 0, so fades never go grey (CSS premultiplied blending).
Color _clear(Color c) => c.withAlpha(0);

// ---------------------------------------------------------------------------
// The covers, painted bottom layer first (CSS lists the top layer first).

void _lowTide(Canvas canvas, Rect b) {
  const amber = Color(0xFFF6B04D);
  _linear(canvas, b, 180, const [Color(0xFF0E4552), Color(0xFF1A6470), Color(0xFF1A6470)],
      stops: const [0, 0.66, 1]);
  _radial(canvas, b, 0.5, 0.66, [_c(0xF6B04D, 0.28), _c(0xF6B04D, 0.28), _clear(amber)], const [0, 0.30, 0.52]);
  _radial(canvas, b, 0.5, 0.66, [amber, amber, _clear(amber)], const [0, 0.21, 0.214]);
  // Water band: bottom, 100% x 34%.
  final band = Rect.fromLTWH(b.left, b.bottom - b.height * 0.34, b.width, b.height * 0.34);
  _linear(canvas, band, 180, const [Color(0xFF0A3B45), Color(0xFF06262D)]);
  _linear(canvas, band, 180, [_clear(amber), _clear(amber), _c(0xF6B04D, 0.42), _c(0xF6B04D, 0.42)],
      stops: const [0, 0.07, 0.07, 0.082], repeat: true);
}

void _lantern(Canvas canvas, Rect b) {
  _linear(canvas, b, 160, const [Color(0xFF6B2333), Color(0xFF2A0D17)]);
  const warm = Color(0xFFFF9F5A);
  _radial(canvas, b, 0.34, 0.40, [_c(0xFF9F5A, 0.32), _c(0xFF9F5A, 0.32), _clear(warm)], const [0, 0.20, 0.40]);
  const pale = Color(0xFFFFC48A);
  _radial(canvas, b, 0.67, 0.60, [pale, pale, _clear(pale)], const [0, 0.085, 0.09]);
  _radial(canvas, b, 0.34, 0.40, [warm, warm, _clear(warm)], const [0, 0.12, 0.125]);
}

void _north(Canvas canvas, Rect b) {
  _linear(canvas, b, 180, const [Color(0xFF22325A), Color(0xFF0F172C)]);
  // 42% x 50% sub-box at 50% 38%.
  final w = b.width * 0.42, h = b.height * 0.5;
  final r = Rect.fromLTWH(b.left + (b.width - w) * 0.5, b.top + (b.height - h) * 0.38, w, h);
  _linear(canvas, r, 180, const [Color(0xFFF1E7D2), Color(0xFFD9C7A2)]);
  final line = Paint()..color = const Color(0xFF1B2747);
  canvas.drawRect(Rect.fromLTRB(r.left, r.top + h * 0.48, r.right, r.top + h * 0.52), line);
  canvas.drawRect(Rect.fromLTRB(r.left + w * 0.48, r.top, r.left + w * 0.52, r.bottom), line);
}

void _bloom(Canvas canvas, Rect b) {
  canvas.drawRect(b, Paint()..color = const Color(0xFF2F7A4B));
  // repeating-conic-gradient: 20deg wedges, from 12 o'clock, clockwise.
  final c = b.center;
  final reach = math.sqrt(b.width * b.width + b.height * b.height) / 2 + 1;
  final arc = Rect.fromCircle(center: c, radius: reach);
  final wedge = Paint()..color = const Color(0xFF4AA86A);
  const step = 20 * math.pi / 180;
  for (var a = step; a < 2 * math.pi - 1e-6; a += 2 * step) {
    canvas.drawArc(arc, -math.pi / 2 + a, step, true, wedge);
  }
  const dark = Color(0xFF12301F);
  _radial(canvas, b, 0.5, 0.5, [_clear(dark), _clear(dark), dark, dark], const [0, 0.34, 0.345, 1]);
  const lime = Color(0xFFD7F26A);
  _radial(canvas, b, 0.5, 0.5, [lime, lime, _clear(lime)], const [0, 0.09, 0.095]);
}

void _dust(Canvas canvas, Rect b) {
  _linear(canvas, b, 135, const [Color(0xFFD0A77C), Color(0xFF7C4F33)]);
  final w = _c(0xFFFFFF, 0.08);
  _linear(canvas, b, 135, [w, w, _clear(w), _clear(w)], stops: const [0, 0.06, 0.06, 0.12], repeat: true);
}

void _ember(Canvas canvas, Rect b) {
  _linear(canvas, b, 200, const [Color(0xFFE0603A), Color(0xFF5A1A12)]);
  const gold = Color(0xFFFFD27A);
  _radial(canvas, b, 0.6, 0.4, [gold, gold, _clear(gold)], const [0, 0.10, 0.105]);
}

void _mist(Canvas canvas, Rect b) {
  _linear(canvas, b, 160, const [Color(0xFF8AA3B8), Color(0xFF2F3E4F)]);
  final w = _c(0xFFFFFF, 0.35);
  _radial(canvas, b, 0.3, 0.7, [w, w, _clear(w)], const [0, 0.18, 0.40]);
}

void _artist(Canvas canvas, Rect b) {
  _linear(canvas, b, 180, const [Color(0xFF1A6470), Color(0xFF0D3139)]);
  const sand = Color(0xFFF6C27A);
  // ellipse at 50% 100%, farthest-corner: radii (w/sqrt2, h*sqrt2), a 1:2 ellipse.
  final rx = b.width / math.sqrt2;
  final ry = b.height * math.sqrt2;
  canvas.save();
  canvas.translate(b.left + b.width * 0.5, b.bottom);
  canvas.scale(1, ry / rx);
  canvas.drawRect(
    Rect.fromLTRB(-b.width, -b.height * 3, b.width, b.height),
    Paint()
      ..shader = ui.Gradient.radial(Offset.zero, rx, [sand, sand, _clear(sand)], const [0, 0.34, 0.345]),
  );
  canvas.restore();
  _radial(canvas, b, 0.5, 0.36, [sand, sand, _clear(sand)], const [0, 0.20, 0.205]);
}

/// The calm colours a missing cover can take (#151): dark, softly saturated, all
/// readable under ink text at 4.5:1 or better. Hand-picked hues, one lightness.
final List<Color> sereneTitleDiscPalette = List.unmodifiable([
  for (final h in const [190.0, 212.0, 250.0, 292.0, 336.0, 14.0, 38.0, 152.0]) HSLColor.fromAHSL(1, h, 0.34, 0.3).toColor(),
]);

/// A stable (same on every run and every phone) 32-bit FNV-1a hash of [text],
/// trimmed and lower-cased. Not `String.hashCode`, which can change between runs.
int sereneStableHash(String text) {
  var h = 0x811c9dc5;
  for (final u in text.trim().toLowerCase().codeUnits) {
    h = ((h ^ u) * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

/// The disc colour for a cover with no art: the same [title] always gives the same
/// colour.
Color sereneTitleDiscColor(String title) => sereneTitleDiscPalette[sereneStableHash(title) % sereneTitleDiscPalette.length];

/// The first letter shown on a title disc: the first character of [title] (a whole
/// emoji or accented letter, not half of one), upper-cased. Empty for a blank title.
String sereneTitleInitial(String title) {
  final t = title.trim();
  if (t.isEmpty) return '';
  return t.characters.first.toUpperCase();
}
