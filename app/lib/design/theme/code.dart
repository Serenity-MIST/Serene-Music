/// A theme's own animations: its code runs in the core's locked box and answers with a list
/// of numbers each frame; here they are read, checked and drawn. Whatever is not on the
/// list below is not drawn.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../../core/bridge/generated/theme_api.dart';
import '../../core/themes/theme_package.dart';
import 'effects.dart' show ThemeEffects;

/// One thing to draw: its kind and its numbers.
class _Do {
  const _Do(this.kind, this.n);
  final int kind;
  final Float64List n;
}

class ThemeCode {
  ThemeCode({required this.answers, required this.sprites, required this.ask, this.font, this.closed});

  /// What the code answers itself; the theme's recipes play the rest.
  final Set<String> answers;

  /// The names it draws with, by number.
  final List<String> sprites;
  final String? font;

  /// Asks the box for the next frame.
  final Future<ThemeBoxFrame> Function(String input) ask;

  /// The box was closed because of what the code did.
  final void Function(String why, bool hangs)? closed;

  final List<Map<String, Object?>> _events = [];
  List<_Do> _now = const [];
  List<String> _words = const [];
  double _since = 0;
  bool _asking = false, _busy = false, _over = false;

  /// How many things it draws now.
  int get drawn => _now.length;

  /// It has something on the screen, or is about to.
  bool get moving => !_over && (_asking || _busy || _events.isNotEmpty);

  void tell(String name, Offset at, {Rect? box, Map<String, Object?> more = const {}}) {
    if (_over || _events.length >= 40) return;
    _events.add({'name': name, 'x': at.dx, 'y': at.dy, 'box': box == null ? null : {'x': box.center.dx, 'y': box.center.dy, 'width': box.width, 'height': box.height}, ...more});
  }

  /// The app goes on while the box works; the answer is on the screen a frame later.
  void step(double dt, Size size, Offset pointer, void Function(String name, Offset at) play, {double room = 1}) {
    _since += dt;
    if (_asking || !moving) return;
    final events = [..._events], by = math.min(_since, 0.1);
    _events.clear();
    _since = 0;
    _asking = true;
    unawaited(ask(jsonEncode({'dt': by, 'w': size.width, 'h': size.height, 'x': pointer.dx, 'y': pointer.dy, 'room': room, 'events': events})).then((f) {
      _asking = false;
      if (_over) return;
      if (f.closed.isNotEmpty) {
        stop();
        closed?.call(f.closed, f.hangs);
        return;
      }
      _busy = f.busy;
      _words = f.words;
      _now = _read(f.ops, play);
    }, onError: (Object e) {
      _asking = false;
      if (_over) return;
      stop();
      closed?.call('$e', false);
    }));
  }

  void stop() {
    _over = true;
    _now = const [];
    _events.clear();
    for (final t in _set.values) {
      t.dispose();
    }
    _set.clear();
  }

  /// How many numbers belong to each kind; a path says itself how many follow.
  static const _long = {1: 10, 2: 7, 3: 6, 4: 10, 5: 7, 6: 8, 7: 5, 8: 0, 9: 3};

  List<_Do> _read(Float64List ops, void Function(String name, Offset at) play) {
    final all = <_Do>[];
    var i = 0, plays = 0;
    while (i < ops.length && all.length < 6000) {
      final kind = ops[i].toInt();
      var long = _long[kind];
      if (long == null) break;
      if (kind == 5 && i + 7 < ops.length) long += ops[i + 7].toInt().clamp(0, 20000) * 2;
      if (i + 1 + long > ops.length) break;
      final n = Float64List.sublistView(ops, i + 1, i + 1 + long);
      if (kind == 9) {
        if (plays++ < 12 && _word(n[0]) != null) play(_word(n[0])!, Offset(_at(n[1]), _at(n[2])));
      } else {
        all.add(_Do(kind, n));
      }
      i += 1 + long;
    }
    return all;
  }

  String? _word(double i) => i >= 0 && i < _words.length ? _words[i.toInt()] : null;
  static double _at(double v) => v.isFinite ? v.clamp(-20000, 20000) : 0;
  static double _size(double v, [double most = 6000]) => v.isFinite ? v.clamp(0, most) : 0;
  static double _part(double v) => v.isFinite ? v.clamp(0, 1) : 0;

  static const _blends = [BlendMode.srcOver, BlendMode.screen, BlendMode.plus, BlendMode.multiply, BlendMode.overlay, BlendMode.lighten, BlendMode.softLight];
  static BlendMode _blend(double v) => _blends[v.toInt().clamp(0, _blends.length - 1)];
  static Color _colour(double v, double opacity) {
    final c = Color(v.toInt() & 0xFFFFFFFF);
    return c.withValues(alpha: c.a * _part(opacity));
  }

  final Map<String, TextPainter> _set = {};

  void paint(Canvas c, ThemeEffects fx) {
    var open = 0;
    for (final d in _now) {
      final n = d.n;
      switch (d.kind) {
        case 1:
          final name = sprites.elementAtOrNull(n[0].toInt()), film = fx.films[name], i = film?.image ?? fx.sprites[name];
          if (i == null) continue;
          c.save();
          c.translate(_at(n[1]), _at(n[2]));
          c.rotate(_at(n[4]) * math.pi / 180);
          if (n[7] != 1 || n[8] != 1) c.scale(_at(n[7]), _at(n[8]));
          ThemeEffects.drawSprite(c, i, _size(n[3]), _part(n[5]), _blend(n[6]), film == null ? null : ThemeEffects.drawing(film, n[9].toInt().clamp(0, film.film.frames - 1)));
          c.restore();
        case 2:
          c.drawCircle(Offset(_at(n[0]), _at(n[1])), _size(n[2]), _ink(n[3], n[4], n[5], n[6]));
        case 3:
          final at = Offset(_at(n[0]), _at(n[1])), r = _size(n[2]);
          if (r <= 0) continue;
          final colour = _colour(n[3], n[4]);
          c.drawCircle(at, r, Paint()
            ..blendMode = _blend(n[5])
            ..shader = ui.Gradient.radial(at, r, [colour, colour.withValues(alpha: 0)]));
        case 4:
          c.save();
          c.translate(_at(n[0]), _at(n[1]));
          c.rotate(_at(n[6]) * math.pi / 180);
          c.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: _size(n[2]), height: _size(n[3])), Radius.circular(_size(n[5]))), _ink(n[4], n[7], n[8], n[9]));
          c.restore();
        case 5:
          c.drawPath(_path(n), _ink(n[0], n[1], n[4], n[5]));
        case 6:
          _text(c, n);
        case 7:
          open++;
          c.save();
          c.translate(_at(n[0]), _at(n[1]));
          c.rotate(_at(n[2]) * math.pi / 180);
          c.scale(_at(n[3]), _at(n[4]));
        case 8:
          if (open > 0) {
            open--;
            c.restore();
          }
      }
    }
    for (; open > 0; open--) {
      c.restore();
    }
  }

  static Paint _ink(double colour, double line, double opacity, double blend) => Paint()
    ..color = _colour(colour, opacity)
    ..blendMode = _blend(blend)
    ..style = line > 0 ? PaintingStyle.stroke : PaintingStyle.fill
    ..strokeWidth = _size(line, 400)
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  static Path _path(Float64List n) {
    final count = (n.length - 7) ~/ 2, closed = n[2] == 1;
    Offset p(int i) => Offset(_at(n[7 + i * 2]), _at(n[8 + i * 2]));
    final path = Path()..moveTo(p(0).dx, p(0).dy);
    if (n[3] == 1 && count > 2) {
      // Through the middles, bending at the points.
      for (var i = 1; i < count - 1; i++) {
        final m = i == count - 2 ? p(i + 1) : (p(i) + p(i + 1)) / 2;
        path.quadraticBezierTo(p(i).dx, p(i).dy, m.dx, m.dy);
      }
    } else {
      for (var i = 1; i < count; i++) {
        path.lineTo(p(i).dx, p(i).dy);
      }
    }
    if (closed) path.close();
    return path;
  }

  void _text(Canvas c, Float64List n) {
    final words = _word(n[0]);
    if (words == null) return;
    final size = _size(n[3], 400), weight = FontWeight.values[(n[6] ~/ 100 - 1).clamp(0, 8)], colour = _colour(n[4], n[5]);
    if (size < 1) return;
    if (_set.length > 120) {
      for (final t in _set.values) {
        t.dispose();
      }
      _set.clear();
    }
    final t = _set['$words|$size|${weight.value}|${colour.toARGB32()}'] ??= TextPainter(
      textDirection: TextDirection.ltr,
      maxLines: 1,
      text: TextSpan(text: words, style: TextStyle(fontFamily: font, fontSize: size, fontWeight: weight, color: colour)),
    )..layout();
    c.save();
    c.translate(_at(n[1]), _at(n[2]));
    c.rotate(_at(n[7]) * math.pi / 180);
    t.paint(c, Offset(-t.width / 2, -t.height / 2));
    c.restore();
  }

  /// Opens the box for [code]. Throws what is wrong with the code, in words.
  static Future<ThemeCode> open(String code, {required ThemeSide side, required bool light, required bool phone, String? font, void Function(String why, bool hangs)? closed}) async {
    final names = {...side.sprites.keys, ...side.films.keys}.toList();
    final b = await themeBoxOpen(code: code, setup: jsonEncode({'sprites': names, 'dark': !light, 'phone': phone}));
    return ThemeCode(answers: b.answers.toSet(), sprites: names, font: font, closed: closed, ask: (input) => themeBoxFrame(id: b.id, input: input));
  }
}
