/// A theme's own opening: pictures and words with key poses on a 300 x 640 screen, fitted
/// to this one, and how it gives way to Home. The theme brings the numbers; the moves are
/// made here.
library;

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core/themes/theme_now.dart' show readPicture;
import '../../core/themes/theme_package.dart';
import '../../core/themes/theme_shop.dart';
import 'effects.dart';

double _num(Object? v, double or, double least, double most) => v is num && v.isFinite ? v.toDouble().clamp(least, most) : or;
Map<String, Object?> _map(Object? v) => v is Map<String, Object?> ? v : const {};
List<Object?> _list(Object? v) => v is List ? v : const [];
double _part(double v) => v.clamp(0.0, 1.0);

/// Where one thing is at one moment: second, x, y, scale, turn, opacity and the way to it.
class _Key {
  _Key(List<Object?> k) : at = _num(k.elementAtOrNull(0), 0, 0, 20), v = [for (var i = 1; i < 6; i++) _num(k.elementAtOrNull(i), i == 3 || i == 5 ? 1 : 0, -4000, 4000)], ease = k.elementAtOrNull(6);
  final double at;
  final List<double> v;
  final Object? ease;
}

class _Item {
  _Item(this.keys, this.width, {this.sprite, this.words, this.ease, this.blend = BlendMode.srcOver, this.flap = 0, this.flapUntil = 99});
  final List<_Key> keys;
  final double width, flap, flapUntil;
  final String? sprite;
  final TextPainter? words;
  final Object? ease;
  final BlendMode blend;
  ui.Image? image;

  double get biggest => keys.fold(0, (m, k) => math.max(m, k.v[2].abs()));
}

class _Fire {
  _Fire(List<Object?> f) : at = _num(f.elementAtOrNull(0), 0, 0, 20), name = '${f.elementAtOrNull(1)}', place = Offset(_num(f.elementAtOrNull(2), 150, -500, 1000), _num(f.elementAtOrNull(3), 320, -500, 1500));
  final double at;
  final String name;
  final Offset place;
}

class ThemeOpening {
  ThemeOpening._(this.length, this.background, this.ground, this._items, this._fires, this._over, this._reveal, this._settle, this.handoff, this.still);

  /// How long it plays, and how long it takes to give way to Home (0: it fades).
  final double length, handoff;

  /// With "remove animations" on: how long its last picture stays.
  final double still;
  final Color ground;
  final Gradient? background;
  final List<_Item> _items;
  final List<_Fire> _fires, _over;
  final Map<String, Object?> _reveal, _settle;

  /// The one that plays when Serene opens; null for Serene's own.
  static ThemeOpening? now;

  /// How many seconds of the opening have played.
  static double played = 0;

  /// Seconds since the opening began to give way; null when it is not on. The parts of
  /// Home come in with it ([OpeningPart]).
  static final leaving = ValueNotifier<double?>(null);

  /// Reads the opening of [side] with its pictures, sharp enough for a screen of [size]
  /// (in pixels). Null when it has none or it cannot be read.
  static Future<ThemeOpening?> read(KeptTheme theme, ThemeSide side, Size size) async {
    final l = side.launch;
    if (l == null) return null;
    try {
      final items = <_Item>[];
      for (final raw in _list(l['items']).take(80)) {
        final i = _map(raw);
        final keys = [for (final k in _list(i['keys']).take(40)) if (k is List) _Key(k)];
        if (keys.isEmpty) continue;
        final words = i['text'] is String ? _words(theme.package, i) : null;
        if (words == null && i['sprite'] is! String) continue;
        items.add(_Item(keys, _num(i['width'], 60, 1, 1200), sprite: words == null ? i['sprite']! as String : null, words: words, ease: i['ease'], blend: _blends[i['blend']] ?? BlendMode.srcOver, flap: _num(i['flap'], 0, 0, 40), flapUntil: _num(i['flapUntil'], 99, 0, 99)));
      }
      final k = size.height / 640, most = <String, double>{};
      for (final i in items) {
        if (i.sprite != null) most[i.sprite!] = math.max(most[i.sprite!] ?? 0, i.width * i.biggest * k);
      }
      final images = <String, ui.Image>{};
      await Future.wait([
        for (final e in most.entries)
          () async {
            final path = side.sprites[e.key];
            if (path == null) return;
            try {
              images[e.key] = await readPicture(theme.file(path), wide: e.value.clamp(16, 2048));
            } catch (_) {/* the rest still plays */}
          }(),
      ]);
      for (final i in items) {
        i.image = images[i.sprite];
      }
      final h = _map(l['handoff']);
      final (ground, gradient) = groundOf(l['background'], side);
      return ThemeOpening._(
        _num(l['length'], 1.5, 0.1, 6),
        gradient,
        ground,
        items,
        [for (final f in _list(l['fire']).take(12)) if (f is List) _Fire(f)],
        [for (final f in _list(h['fire']).take(12)) if (f is List) _Fire(f)],
        _map(h['reveal']),
        _map(h['settle']),
        h.isEmpty ? 0 : _num(h['length'], 1, 0.1, 3),
        _num(h['still'], 0.7, 0, 3),
      );
    } catch (_) {
      return null;
    }
  }

  static const _blends = {'screen': BlendMode.screen, 'lighten': BlendMode.lighten, 'plus-lighter': BlendMode.plus, 'multiply': BlendMode.multiply, 'overlay': BlendMode.overlay, 'soft-light': BlendMode.softLight, 'color-dodge': BlendMode.colorDodge};

  static TextPainter _words(ThemePackage p, Map<String, Object?> i) {
    final f = RegExp(r'^(\d{3})?\s*([\d.]+)px').firstMatch('${i['font'] ?? '400 34px'}'), face = '${i['face'] ?? ''}', text = '${i['text']}';
    return TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(
        text: text.length > 40 ? text.substring(0, 40) : text,
        style: TextStyle(
          fontFamily: p.fonts.containsKey(face) ? ThemePackage.familyFor(p.id, face) : null,
          fontSize: (double.tryParse(f?[2] ?? '') ?? 34).clamp(4, 200),
          fontWeight: FontWeight.values[((int.tryParse(f?[1] ?? '') ?? 400) ~/ 100 - 1).clamp(0, 8)],
          color: colourOf(i['color']) ?? const Color(0xFFFFFFFF),
        ),
      ),
    )..layout();
  }

  /// The colours and places of a CSS gradient; null when one is not a colour.
  static (List<Color>, List<double>)? _stops(String of) {
    final colours = <Color>[], stops = <double>[], parts = of.split(RegExp(r',(?![^(]*\))')).take(8).toList();
    for (final (n, raw) in parts.indexed) {
      final s = raw.trim(), at = s.lastIndexOf(' '), placed = at > 0 && !s.endsWith(')');
      final c = colourOf(placed ? s.substring(0, at) : s);
      if (c == null) return null;
      colours.add(c);
      final place = placed ? (double.tryParse(s.substring(at + 1).replaceAll('%', '')) ?? 0) / 100 : parts.length < 2 ? 1.0 : n / (parts.length - 1);
      stops.add(math.max(stops.lastOrNull ?? 0, _part(place)));
    }
    return (colours, stops);
  }

  /// A colour, `linear-gradient(#B9BCCB 0,#E9E9EF 68%,#F8F7F9 100%)` from top to bottom, or
  /// `radial-gradient(110% 62% at 50% 44%,#6B2620 0,#3A1816 48%,#1C1011 100%)`.
  @visibleForTesting
  static (Color, Gradient?) groundOf(Object? v, ThemeSide side) {
    final plain = colourOf(v);
    if (plain != null) return (plain, null);
    double part(String s) => (double.tryParse(s.replaceAll('%', '')) ?? 0) / 100;
    final line = RegExp(r'^linear-gradient\((?:\s*(?:180deg|to bottom)\s*,)?(.+)\)$').firstMatch('$v');
    if (line != null) {
      final got = _stops(line[1]!);
      if (got == null) return (side.skin.bg, null);
      return (got.$1.last, got.$1.length < 2 ? null : LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: got.$1, stops: got.$2));
    }
    final m = RegExp(r'^radial-gradient\(\s*([\d.]+)%\s+([\d.]+)%\s+at\s+([\d.]+)%\s+([\d.]+)%\s*,(.+)\)$').firstMatch('$v');
    if (m == null) return (side.skin.bg, null);
    final got = _stops(m[5]!);
    if (got == null) return (side.skin.bg, null);
    final (colours, stops) = got;
    if (colours.length < 2) return (colours.first, null);
    return (colours.last, RadialGradient(center: Alignment(part(m[3]!) * 2 - 1, part(m[4]!) * 2 - 1), radius: 1, colors: colours, stops: stops, transform: _Oval(part(m[1]!), part(m[2]!), Offset(part(m[3]!), part(m[4]!)))));
  }

  static (double, Offset) fit(Size s) => (s.height / 640, Offset((s.width - 300 * s.height / 640) / 2, 0));

  /// Plays the effects due between [from] and [to], seconds since the start.
  void fire(double from, double to, Size size) {
    played = to;
    final (k, o) = fit(size);
    for (final f in _fires) {
      if (f.at >= from && f.at < to) ThemeEffects.instance.play(f.name, at: o + f.place * k);
    }
    final big = size.bottomRight(Offset.zero).distance / const Offset(300, 640).distance;
    for (final f in _over) {
      final at = length + f.at;
      if (at >= from && at < to) ThemeEffects.instance.play(f.name, at: o + f.place * k, scale: big);
    }
  }

  void paint(Canvas c, Size size, double t) {
    final (k, o) = fit(size);
    final all = Offset.zero & size;
    final left = t - length;
    final going = left > 0 && handoff > 0;
    if (going) c.saveLayer(all, Paint());
    final back = Paint()..color = ground;
    if (background != null) back.shader = background!.createShader(all);
    c.drawRect(all, back);
    c.save();
    c.clipRect(all);
    c.translate(o.dx, o.dy);
    c.scale(k);
    for (final i in _items) {
      _item(c, i, t);
    }
    c.restore();
    if (going) {
      // A soft-edged hole opens; on water it lies flat.
      final at = _list(_reveal['at']), p = o + Offset(_num(at.elementAtOrNull(0), 150, 0, 300), _num(at.elementAtOrNull(1), 250, 0, 640)) * k, flat = _num(_reveal['squash'], 1, 0.1, 4);
      final far = Offset(math.max(p.dx, size.width - p.dx), math.max(p.dy, size.height - p.dy) / flat).distance, soft = far * _num(_reveal['soft'], 0.2, 0, 1);
      final done = easeNamed(_reveal['ease'], _part((left - _num(_reveal['start'], 0, 0, 3)) / _num(_reveal['time'], 0.7, 0.05, 3)));
      if (done > 0) {
        final r = (far + soft) * done, clear = math.max(0.0, r - soft) / r;
        c.translate(p.dx, p.dy);
        c.scale(1, flat);
        c.drawRect(
          Rect.fromCircle(center: Offset.zero, radius: (size.width + size.height) * 2 / math.min(1, flat)),
          Paint()
            ..blendMode = BlendMode.dstIn
            ..shader = ui.Gradient.radial(Offset.zero, r, const [Color(0x00000000), Color(0xFF000000)], [math.min(clear, 0.999), 1]),
        );
      }
      c.restore();
    }
  }

  void _item(Canvas c, _Item i, double t) {
    final keys = i.keys;
    if (t < keys.first.at) return;
    var a = keys.first, b = a;
    for (var j = 0; j < keys.length; j++) {
      if (t >= keys[j].at) {
        a = keys[j];
        b = j + 1 < keys.length ? keys[j + 1] : a;
      }
    }
    final q = identical(a, b) || b.at <= a.at ? 0.0 : easeNamed(b.ease ?? i.ease, _part((t - a.at) / (b.at - a.at)));
    double v(int n) => a.v[n] + (b.v[n] - a.v[n]) * q;
    final o = _part(v(4)), s = v(2);
    if (o == 0 || s == 0) return;
    final wing = i.flap > 0 && t < i.flapUntil ? 0.3 + 0.7 * math.cos(t * i.flap * math.pi).abs() : 1.0;
    c.save();
    c.translate(v(0), v(1));
    c.rotate(v(3) * math.pi / 180);
    c.scale(s * wing, s);
    final words = i.words, image = i.image;
    if (words != null) {
      final box = Rect.fromCenter(center: Offset.zero, width: words.width + 40, height: words.height + 20);
      if (o < 1) c.saveLayer(box, Paint()..color = Color.from(alpha: o, red: 0, green: 0, blue: 0));
      words.paint(c, Offset(-words.width / 2, -words.height / 2));
      if (o < 1) c.restore();
    } else if (image != null) {
      ThemeEffects.drawSprite(c, image, i.width, o, i.blend);
    }
    c.restore();
  }

  /// How far in the part of Home at [place] (0 first, 1 last) is, [left] seconds on.
  double settled(double place, double left) => easeNamed(_settle['ease'] ?? 'out', _part((left - _num(_settle['start'], 0.2, 0, 3) - place * _num(_settle['over'], 0.4, 0, 3)) / _num(_settle['time'], 0.35, 0.05, 3)));
  double get rise => _num(_settle['rise'], 12, -200, 200);
  double get from => _num(_settle['from'], 1, 0.1, 3);

  void dispose() {
    for (final i in _items) {
      i.words?.dispose();
    }
    for (final i in {for (final i in _items) ?i.image}) {
      i.dispose();
    }
    _items.clear();
  }
}

/// CSS sizes a gradient's oval by parts of the box; Flutter's is a circle of the short side.
class _Oval extends GradientTransform {
  const _Oval(this.w, this.h, this.at);
  final double w, h;
  final Offset at;
  @override
  Matrix4 transform(Rect b, {TextDirection? textDirection}) {
    final x = b.left + b.width * at.dx, y = b.top + b.height * at.dy, r = b.shortestSide;
    return Matrix4.identity()
      ..translateByDouble(x, y, 0, 1)
      ..scaleByDouble(b.width * w / r, b.height * h / r, 1, 1)
      ..translateByDouble(-x, -y, 0, 1);
  }
}

class ThemeOpeningPainter extends CustomPainter {
  ThemeOpeningPainter(this.opening, this.time);
  final ThemeOpening opening;
  final double time;
  @override
  void paint(Canvas canvas, Size size) => opening.paint(canvas, size, time);
  @override
  bool shouldRepaint(ThemeOpeningPainter old) => old.time != time || old.opening != opening;
}

/// One part of Home. While a theme's opening gives way, the parts come in one after
/// another: [place] 0 is the first and 1 the last. Any other time it is just [child].
class OpeningPart extends StatelessWidget {
  const OpeningPart(this.place, {super.key, required this.child});
  final double place;
  final Widget child;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double?>(
    valueListenable: ThemeOpening.leaving,
    child: child,
    builder: (_, left, child) {
      final o = left == null ? null : ThemeOpening.now, q = o?.settled(place, left!) ?? 1.0;
      return Opacity(
        opacity: _part(q),
        child: Transform.translate(
          offset: Offset(0, (o?.rise ?? 0) * (1 - q)),
          child: Transform.scale(scale: o == null ? 1 : o.from + (1 - o.from) * q, child: child),
        ),
      );
    },
  );
}
