/// Plays a theme's effects: petals, butterflies, water, light. The theme brings pictures
/// and numbers; every move is made here. One layer lies over the whole app, and it only
/// works while something is on it, so it costs nothing the rest of the time.
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../../core/themes/theme_package.dart';
import 'code.dart';

/// One thing on the layer. [draw] gets how far along it is (0 to 1), its age and the time
/// since the last frame, in seconds.
class _Piece {
  _Piece(this.life, double delay, this.draw) : age = -delay;
  final double life;
  double age;
  Offset about = Offset.zero;
  double scale = 1;
  final void Function(Canvas c, double t, double age, double dt) draw;
}

/// Numbers as a theme writes them: `12`, or `[8, 16]` for any between. Whatever is not a
/// sensible number becomes [or], and everything stays between [least] and [most].
class _Nums {
  _Nums(this.of, this.rnd);
  final Map<String, Object?> of;
  final math.Random rnd;
  double n(String k, double or, {double least = -4000, double most = 4000}) {
    final v = of[k];
    if (v is num) return v.isFinite ? v.toDouble().clamp(least, most) : or;
    if (v is List && v.length == 2 && v[0] is num && v[1] is num) {
      final a = (v[0] as num).toDouble(), b = (v[1] as num).toDouble();
      return (a + rnd.nextDouble() * (b - a)).clamp(least, most);
    }
    return or;
  }

  double range(String k, double a, double b, {double least = -4000, double most = 4000}) => of[k] == null ? a + rnd.nextDouble() * (b - a) : n(k, a, least: least, most: most);
  double life(double a, double b) => range('life', a, b, least: 0.02, most: 6);
  double get delay => n('delay', 0, least: 0, most: 5);
  double get opacity => n('opacity', 1, least: 0, most: 1);
  bool yes(String k) => of[k] == true || of[k] is num && of[k] != 0;
  double? maybe(String k) => of[k] is num || of[k] is List ? n(k, 0) : null;
}

double easeOut(double t) => 1 - math.pow(1 - t, 3).toDouble();
double easeBack(double t) => 1 + 2.7 * math.pow(t - 1, 3) + 1.7 * math.pow(t - 1, 2);
double easeInOut(double t) => t < 0.5 ? 4 * t * t * t : 1 - math.pow(-2 * t + 2, 3) / 2;
double easeNamed(Object? name, double t) => switch (name) {
  'out' => easeOut(t),
  'back' => easeBack(t),
  'in' => t * t * t,
  'lin' => t,
  _ => easeInOut(t),
};

double _fade(double t, [double a = 0.08, double b = 0.55]) => t < a ? t / a : t > b ? math.max(0, 1 - (t - b) / math.max(1 - b, 0.0001)) : 1;

const _d = math.pi / 180;

class ThemeEffects {
  ThemeEffects._();
  static final instance = ThemeEffects._();

  /// The side of the theme that is on; null plays nothing.
  ThemeSide? side;

  /// Its pictures, by the names the effects use.
  Map<String, ui.Image> sprites = const {};

  /// Its films, by the same names. They can come a little after the pictures.
  Map<String, ({ui.Image image, Film film})> films = const {};

  /// The theme's own code, once it runs; it answers before the recipes do.
  ThemeCode? get code => _code;
  ThemeCode? _code;
  set code(ThemeCode? c) {
    _code?.stop();
    _code = c;
    _frame.value++;
  }

  /// Which of them the user left on.
  bool Function(ThemeCue cue) allowed = (_) => true;

  /// How large the user wants each of them, 1 as the theme's maker made it.
  double Function(ThemeCue cue) sizeOf = (_) => 1;

  /// "Remove animations" is on.
  bool calm = false;
  Size size = Size.zero;

  final _rnd = math.Random();
  final _frame = ValueNotifier<int>(0);
  final List<_Piece> _pieces = [];
  Ticker? _ticker;
  Duration _last = Duration.zero;
  Offset pointer = Offset.zero, _lastTrail = Offset.zero;
  double _trailAt = -1;
  final _clock = Stopwatch()..start();
  int _cues = 0;

  @visibleForTesting
  int get pieces => _pieces.length;
  @visibleForTesting
  Iterable<double> get scales => _pieces.map((p) => p.scale);

  /// How many of the app's own cues were played; tells a plain tap from one that did something.
  int get cues => _cues;

  static const _most = 420;

  /// How much of an effect this device draws, 1 for all of it. It goes down when effects
  /// come out late and up again when they are smooth for a while (see [measured]).
  double room = 1;
  int _smooth = 0;

  /// Told how each effect went: its names, when it began, how long and the most pieces.
  void Function(String names, DateTime began, double seconds, int pieces)? onPlayed;
  final _names = <String>{};
  DateTime _began = DateTime(0);
  int _peak = 0;

  /// [late] of its [frames] frames took more than 33 ms.
  void measured({required int frames, required int late}) {
    if (frames < 8) return;
    if (late * 5 >= frames) {
      _smooth = 0;
      room = room > 0.8 ? 0.7 : 0.45;
    } else if (late * 30 < frames && ++_smooth >= 8) {
      _smooth = 0;
      room = room < 0.6 ? 0.7 : 1;
    }
  }

  int _some(double count) => count <= 3 ? count.round() : math.max(3, (count * room).round());

  /// Big covers on the screen, the newest last: next and previous play there.
  final List<State> covers = [];

  Rect? _pressed;
  int _pressedAt = -10000;

  static Rect? boxOf(BuildContext? context) {
    final o = context?.mounted ?? false ? context!.findRenderObject() : null;
    return o is RenderBox && o.attached && o.hasSize ? MatrixUtils.transformRect(o.getTransformTo(null), Offset.zero & o.size) : null;
  }

  /// Every button says it was pressed before it does what it does, so what comes of it
  /// (a song starts, a like is saved) can play in the right place.
  void pressing(BuildContext context) {
    if (side == null) return;
    _pressed = boxOf(context);
    _pressedAt = _clock.elapsedMilliseconds;
  }

  /// What a press led to. Quiet when nobody pressed anything just now: a song that ends
  /// by itself throws no petals.
  void came(ThemeCue c) {
    if (side == null || _clock.elapsedMilliseconds - _pressedAt > 700) return;
    _pressedAt = -10000; // one answer to one press
    Rect? box = _pressed;
    if (c == ThemeCue.next || c == ThemeCue.prev) box = covers.isEmpty ? box : boxOf(covers.last.context) ?? box;
    _cue(c, box, null);
  }

  /// Something happened: [context] is what was pressed. Without a place it is where the
  /// finger or the mouse was last.
  void cue(ThemeCue cue, {BuildContext? context, Offset? at}) {
    if (side != null) _cue(cue, boxOf(context), at);
  }

  void _cue(ThemeCue cue, Rect? box, Offset? at) {
    if (cue != ThemeCue.tap) _cues++;
    if (side == null || calm || !allowed(cue)) return;
    if (cue == ThemeCue.move || cue == ThemeCue.drag) {
      final own = code?.answers.contains(cue.name) ?? false;
      final e = own ? const Effect([], every: 16, distance: 3) : side!.effects[cue.name], p = at ?? pointer, now = _clock.elapsedMilliseconds.toDouble();
      if (e == null || now - _trailAt < e.every || (p - _lastTrail).distance < e.distance) return;
      _trailAt = now;
      _lastTrail = p;
    }
    final where = at ?? (box != null && !box.inflate(24).contains(pointer) ? box.center : pointer);
    if (code?.answers.contains(cue.name) ?? false) {
      final k = sizeOf(cue);
      // What runs over the screen or along with the finger stays in its place; only its pictures change.
      final each = switch (cue) { ThemeCue.drag || ThemeCue.move || ThemeCue.mode || ThemeCue.theme => true, _ => false };
      return tell(cue.name, where, box: box, more: {if (k != 1) 'size': k, if (k != 1 && each) 'each': true});
    }
    play(cue.name, at: where, box: box, by: sizeOf(cue));
  }

  /// Lets the theme's code know of something, and keeps the frames coming while it draws.
  void tell(String name, Offset at, {Rect? box, Map<String, Object?> more = const {}}) {
    if (code == null || calm || !code!.answers.contains(name)) return;
    _names.add(name);
    code!.tell(name, at, box: box, more: more);
    _wake();
  }

  /// [scale] enlarges all of it about [at], for a window much bigger than a phone.
  /// [by] is how large the user wants it: each layer about its own middle.
  void play(String name, {required Offset at, Rect? box, double scale = 1, double by = 1}) {
    final e = side?.effects[name];
    if (e == null || calm) return;
    _names.add(name);
    final before = _pieces.length;
    for (final l in e.layers) {
      final p = switch (l.of['at']) {
        'screen' => size.center(Offset.zero),
        'element' when box != null => box.center,
        _ => at,
      };
      final from = _pieces.length;
      _layer(l, p, box == null ? 20 : math.min(box.width, box.height) / 2, by);
      // Pictures that cross the screen still cross all of it, and a sweep still reaches the corners.
      if (by == 1 || l.kind == 'flock' || l.kind == 'sweep') continue;
      for (final x in _pieces.skip(from)) {
        x
          ..about = p
          ..scale = by;
      }
    }
    if (scale != 1) {
      for (final p in _pieces.skip(before)) {
        p
          ..about = at
          ..scale = scale;
      }
    }
    if (_pieces.isNotEmpty) _wake();
  }

  void _wake() {
    if (_ticker == null || _ticker!.isActive) return;
    _last = Duration.zero;
    _began = DateTime.now();
    _peak = 0;
    _ticker!.start();
  }

  void clear() {
    _pieces.clear();
    _ticker?.stop();
    _frame.value++;
  }

  void _add(double life, double delay, void Function(Canvas c, double t, double age, double dt) draw) {
    if (_ticker == null) return;
    if (_pieces.length >= _most) _pieces.removeAt(0);
    _pieces.add(_Piece(life, delay, draw));
  }

  double _dt = 0;
  void _tick(Duration t) {
    _dt = _last == Duration.zero ? 0 : math.min((t - _last).inMicroseconds / 1e6, 0.05);
    _last = t;
    for (final p in _pieces) {
      p.age += _dt;
    }
    _pieces.removeWhere((p) => p.age >= p.life);
    code?.step(_dt, size, pointer, (name, at) => play(name, at: at), room: room);
    _peak = math.max(_peak, _pieces.length + (code?.drawn ?? 0));
    if (_pieces.isEmpty && !(code?.moving ?? false)) {
      _ticker!.stop();
      if (_names.isNotEmpty) onPlayed?.call(_names.join(', '), _began, DateTime.now().difference(_began).inMilliseconds / 1000, _peak);
      _names.clear();
    }
    _frame.value++;
  }

  void _paint(Canvas c) {
    for (final p in _pieces) {
      if (p.age < 0) continue;
      c.save();
      if (p.scale != 1) {
        c.translate(p.about.dx, p.about.dy);
        c.scale(p.scale);
        c.translate(-p.about.dx, -p.about.dy);
      }
      p.draw(c, p.age / p.life, p.age, _dt);
      c.restore();
    }
    code?.paint(c, this);
    // Painted again without time passing (a resize): nothing may move twice.
    _dt = 0;
  }

  ui.Image? _sprite(Object? name) {
    final n = name is List && name.isNotEmpty ? name[_rnd.nextInt(name.length)] : name;
    return n is String ? sprites[n] : null;
  }

  /// Where drawing [k] of a film is. Half a pixel in, so the one beside it never shows.
  static Rect drawing(({ui.Image image, Film film}) film, int k) {
    final f = film.film, w = film.image.width / f.across, h = film.image.height / f.down;
    return Rect.fromLTWH(k % f.across * w, k ~/ f.across * h, w, h).deflate(0.5);
  }

  /// Draws each kind of thing once where nobody sees it. A PC makes each kind ready the
  /// first time it is drawn, which can take it a second: better now than in the first tap.
  Future<void> warm() async {
    final all = {...sprites.values, for (final f in films.values) f.image};
    void shape(Canvas c, Paint p) => c.drawCircle(const Offset(32, 32), 20, p);
    const a = Color(0x80FFFFFF), b = Color(0x00FFFFFF);
    final kinds = <void Function(Canvas c)>[
      for (final i in all)
        (c) {
          c.translate(32, 32);
          c.rotate(0.3);
          drawSprite(c, i, 40, 0.5);
        },
      if (all.isNotEmpty)
        for (final blend in const [BlendMode.screen, BlendMode.plus])
          (c) {
            c.translate(32, 32);
            c.rotate(0.3);
            drawSprite(c, all.first, 40, 0.5, blend);
          },
      (c) => shape(c, Paint()..color = a),
      (c) => shape(c, Paint()..color = a..style = PaintingStyle.stroke..strokeWidth = 1.6),
      (c) => c.drawOval(const Rect.fromLTWH(8, 20, 48, 24), Paint()..color = a..style = PaintingStyle.stroke..strokeWidth = 1.6),
      (c) => shape(c, Paint()..shader = ui.Gradient.radial(const Offset(32, 32), 20, const [a, b])),
      (c) => c.drawPath(Path()..moveTo(8, 8)..quadraticBezierTo(50, 10, 40, 50)..close(), Paint()..shader = ui.Gradient.linear(Offset.zero, const Offset(0, 64), const [a, b])),
      (c) => c.drawPath(Path()..moveTo(8, 8)..quadraticBezierTo(50, 10, 40, 50), Paint()..color = a..style = PaintingStyle.stroke..strokeWidth = 2..strokeCap = StrokeCap.round),
    ];
    for (final k in kinds) {
      // Never while something plays; one at a time, so the app stays quick in between.
      while (_ticker?.isActive ?? false) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      final rec = ui.PictureRecorder();
      try {
        k(Canvas(rec));
      } catch (_) {/* a picture that went away with its theme */}
      final p = rec.endRecording();
      (await p.toImage(64, 64)).dispose();
      p.dispose();
      await Future<void>.delayed(const Duration(milliseconds: 30));
    }
  }

  static final _ink = Paint()..filterQuality = FilterQuality.medium;
  static void drawSprite(Canvas c, ui.Image i, double width, [double opacity = 1, BlendMode blend = BlendMode.srcOver, Rect? part]) {
    final o = opacity.clamp(0.0, 1.0);
    if (o == 0 || width <= 0) return;
    final from = part ?? Rect.fromLTWH(0, 0, i.width.toDouble(), i.height.toDouble()), h = width * from.height / from.width;
    c.drawImageRect(i, from, Rect.fromCenter(center: Offset.zero, width: width, height: h), _ink
      ..blendMode = blend
      ..color = Color.from(alpha: o, red: 0, green: 0, blue: 0));
  }

  void _layer(EffectLayer l, Offset p, double rx, double by) {
    final n = _Nums(l.of, _rnd);
    switch (l.kind) {
      case 'burst':
        _burst(n, p, rx);
      case 'stamp':
        _stamp(n, p);
      case 'bloom':
        _bloom(n, p);
      case 'ring':
        _ring(n, p, rx);
      case 'glow':
        _glow(n, p, rx);
      case 'beam':
        _beam(n, p);
      case 'flock':
        _flock(n, by);
      case 'sweep':
        _sweep(n, p);
    }
  }

  /// How far from the middle of the pressed thing its rim is, when the theme asks for it.
  static double _edge(_Nums n, double rx) => switch (n.of['edge']) { true => rx, final num v => rx * v.clamp(0, 10), _ => 0 };

  /// Pieces thrown out: petals, butterflies, drops, bubbles.
  void _burst(_Nums n, Offset p, double rx) {
    final count = _some(n.n('count', 8, least: 0, most: 80));
    final spread = n.n('spread', 360), angle = n.n('angle', -90), edge = _edge(n, rx);
    final gravity = n.n('gravity', 0), drag = n.n('drag', 1.6, least: 0, most: 30), home = n.maybe('home');
    final scatter = n.n('scatter', 0), scatterY = n.n('scatterY', 0), opacity = n.opacity, stagger = n.n('stagger', 0, least: 0, most: 1);
    final turn = n.n('turn', 90), grow = n.maybe('grow'), fadeIn = n.n('in', 0.06, least: 0, most: 1), hold = n.n('hold', 0.5, least: 0, most: 1), delay = n.delay;
    final follow = n.yes('follow'), face = n.yes('face'), pop = n.yes('pop');
    double either(double by) => by == 0 ? 0 : (_rnd.nextDouble() * 2 - 1) * by;
    for (var k = 0; k < count; k++) {
      final i = _sprite(n.of['sprite']);
      if (i == null) continue;
      final a = ((n.yes('even') ? k / count * 360 : _rnd.nextDouble() * spread - spread / 2) + angle + n.n('jitter', 0)) * _d;
      final v = n.range('speed', 60, 160), rad = edge > 0 ? edge : n.n('radius', 0), size = n.n('size', 18, least: 0, most: 900);
      final spin = n.n('spin', 0), rot = face ? a / _d + turn : n.range('rot', 0, 360), flap = n.n('flap', 0, least: 0, most: 40), tumble = n.maybe('tumble');
      final phase = _rnd.nextDouble() * 2 * math.pi, sway = n.n('sway', 0);
      var x = p.dx + n.n('dx', 0) + math.cos(a) * rad + either(scatter), y = p.dy + n.n('dy', 0) + math.sin(a) * rad + either(scatterY);
      var vx = math.cos(a) * v, vy = math.sin(a) * v;
      _add(n.life(0.6, 1), delay + k * stagger, (c, t, age, dt) {
        final e = math.exp(-drag * dt);
        vx *= e;
        vy = vy * e + gravity * dt;
        if (home != null) {
          vx += (p.dx - x) * home * dt;
          vy += (p.dy - y) * home * dt;
        }
        x += vx * dt + math.sin(age * 3 + phase) * sway * dt;
        y += vy * dt;
        c.translate(x, y);
        c.rotate(follow ? math.atan2(vy, vx) + turn * _d : (rot + spin * age) * _d);
        if (flap > 0) c.scale(0.25 + 0.75 * math.cos(age * flap * math.pi + phase).abs(), 1);
        if (tumble != null) c.scale(1, math.cos(age * tumble + phase) * 0.8 + 0.2);
        final s = grow == null ? 1.0 : 1 + (grow - 1) * t;
        drawSprite(c, i, size * s * (pop ? easeBack(math.min(1, t / 0.25)) : 1), opacity * _fade(t, fadeIn, hold));
      });
    }
  }

  /// One picture that grows, turns and fades in place. With a film it plays the drawings in
  /// [play] (all of them when it says nothing), one each [pace] seconds, and stays on the last.
  void _stamp(_Nums n, Offset p) {
    final film = films[n.of['sprite']], i = film?.image ?? _sprite(n.of['sprite']);
    if (i == null) return;
    final parts = <Rect>[];
    if (film != null) {
      final f = film.film;
      final play = [for (final v in n.of['play'] is List ? (n.of['play']! as List).take(200) : const []) if (v is int && v >= 0 && v < f.frames) v];
      for (final k in play.isEmpty ? Iterable<int>.generate(f.frames) : play) {
        parts.add(drawing(film, k));
      }
    }
    final pace = n.n('pace', 0.034, least: 0.01, most: 2);
    final rot = n.n('rot', 0), size = n.n('size', 60, least: 0, most: 3000), open = n.n('open', 0.6, least: 0.01, most: 1), dx = n.n('dx', 0), dy = n.n('dy', 0), rise = n.n('rise', 0), spin = n.n('spin', 0);
    final from = n.n('from', 0.2), to = n.n('to', 1), squash = n.maybe('squash'), opacity = n.opacity, fadeIn = n.n('in', 0.05, least: 0, most: 1), hold = n.n('hold', 0.5, least: 0, most: 1), move = n.yes('move'), ease = n.of['ease'] ?? 'out';
    _add(n.n('life', 0.8, least: 0.02, most: 6), n.delay, (c, t, age, _) {
      final e = easeNamed(ease, math.min(1, t / open));
      c.translate(p.dx + dx * (move ? e : 1), p.dy + dy * (move ? e : 1) + rise * easeOut(t));
      c.rotate((rot + spin * e) * _d);
      if (squash != null) c.scale(1, squash);
      drawSprite(c, i, size * (from + (to - from) * e), opacity * _fade(t, fadeIn, hold), BlendMode.srcOver, parts.isEmpty ? null : parts[math.min(age ~/ pace, parts.length - 1)]);
    });
  }

  /// A flower that opens petal by petal, from one petal whose base is at the bottom middle.
  void _bloom(_Nums n, Offset p) {
    final i = _sprite(n.of['sprite']), mid = _sprite(n.of['centre']);
    if (i == null) return;
    final count = n.n('count', 5, least: 1, most: 24).round(), size = n.n('size', 26, least: 0, most: 900), rot = n.n('rot', 0), spin = n.n('spin', 20), dx = n.n('dx', 0), dy = n.n('dy', 0), rise = n.n('rise', 0);
    final step = n.n('step', 0.05, least: 0, most: 1), open = n.n('open', 0.3, least: 0.01, most: 1), reach = n.n('reach', 0.52), centre = n.n('centreSize', 0.7), opacity = n.opacity, hold = n.n('hold', 0.55, least: 0, most: 1);
    _add(n.n('life', 0.9, least: 0.02, most: 6), n.delay, (c, t, _, _) {
      c.translate(p.dx + dx, p.dy + dy + rise * easeOut(t));
      c.rotate((rot + spin * easeOut(t)) * _d);
      final o = opacity * _fade(t, 0.04, hold);
      for (var k = 0; k < count; k++) {
        final q = ((t - k * step) / open).clamp(0.0, 1.0);
        if (q == 0) continue;
        c.save();
        c.rotate(k / count * 2 * math.pi);
        c.translate(0, -size * reach * easeBack(q));
        drawSprite(c, i, size * easeBack(q), o);
        c.restore();
      }
      if (mid != null) drawSprite(c, mid, size * centre * easeOut(math.min(1, t / 0.3)), o);
    });
  }

  /// Ripples; squashed they lie flat, like water.
  void _ring(_Nums n, Offset p, double rx) {
    final count = n.n('count', 1, least: 0, most: 12).round(), colours = n.of['color'] is List ? n.of['color']! as List : [n.of['color']];
    final gap = n.n('gap', 0.12, least: 0, most: 2), base = _edge(n, rx), from = n.n('from', 2), to = n.n('to', 40), width = n.n('width', 2, least: 0, most: 200), squash = n.n('squash', 1, least: 0, most: 4), opacity = n.opacity;
    final at = p.translate(n.n('dx', 0), n.n('dy', 0)), dash = [for (final v in n.of['dash'] is List ? n.of['dash']! as List : const []) if (v is num && v > 0.5) v.toDouble()];
    for (var k = 0; k < count && colours.isNotEmpty; k++) {
      final colour = colourOf(colours[k % colours.length]);
      if (colour == null) continue;
      _add(n.n('life', 0.7, least: 0.02, most: 6), n.delay + k * gap, (c, t, _, _) {
        final r = base + from + (to - from) * easeOut(t);
        if (r <= 0) return;
        final o = opacity * (1 - t) * (t < 0.05 ? t / 0.05 : 1);
        final ink = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width * (1 - t * 0.6)
          ..color = colour.withValues(alpha: colour.a * o);
        final oval = Rect.fromCenter(center: at, width: r * 2, height: r * 2 * squash);
        if (dash.isEmpty) {
          c.drawOval(oval, ink);
          return;
        }
        // Dashes that run round the ring.
        final round = 2 * math.pi * r, gapBy = dash.length > 1 ? dash[1] : dash[0], one = dash[0] + gapBy;
        for (var s = 0; s < math.min(400, round / one); s++) {
          c.drawArc(oval, (s * one + t * 60) / r, dash[0] / r, false, ink);
        }
      });
    }
  }

  /// Soft light.
  void _glow(_Nums n, Offset p, double rx) {
    final colour = colourOf(n.of['color']);
    if (colour == null) return;
    final base = _edge(n, rx), radius = n.n('radius', 40, least: 1, most: 2000), still = n.of['grow'] == false, opacity = n.n('opacity', 0.6, least: 0, most: 1), at = p.translate(n.n('dx', 0), n.n('dy', 0));
    _add(n.n('life', 0.5, least: 0.02, most: 6), n.delay, (c, t, _, _) {
      final r = base + radius * (still ? 1 : 0.5 + 0.5 * easeOut(t)), o = opacity * _fade(t, 0.15, 0.3);
      c.drawCircle(at, r, Paint()..shader = ui.Gradient.radial(at, r, [colour.withValues(alpha: colour.a * o), colour.withValues(alpha: 0)]));
    });
  }

  /// A stage light from above onto the point.
  void _beam(_Nums n, Offset p) {
    final colour = colourOf(n.of['color']);
    if (colour == null) return;
    final h = n.n('height', 320, least: 1), w = n.n('width', 70, least: 1), ox = math.tan(n.n('angle', 0, least: -80, most: 80) * _d) * h, opacity = n.n('opacity', 0.35, least: 0, most: 1);
    _add(n.n('life', 1, least: 0.02, most: 6), n.delay, (c, t, _, _) {
      final top = Offset(p.dx + ox, p.dy - h), o = opacity * _fade(t, 0.18, 0.55);
      final path = Path()
        ..moveTo(top.dx - 5, top.dy)
        ..lineTo(top.dx + 5, top.dy)
        ..lineTo(p.dx + w / 2, p.dy)
        ..arcTo(Rect.fromCenter(center: p, width: w, height: w * 0.26), 0, math.pi, false)
        ..close();
      c.drawPath(path, Paint()..shader = ui.Gradient.linear(top, p, [colour.withValues(alpha: 0), colour.withValues(alpha: colour.a * o)]));
    });
  }

  /// Pictures that cross the whole screen, for a change of theme or of light and dark.
  void _flock(_Nums n, double by) {
    final count = _some(n.n('count', 18, least: 0, most: 80)), up = n.of['from'] == 'bottom', down = n.of['from'] == 'top', spread = n.n('spread', 20), window = n.n('window', 0.5, least: 0, most: 4), opacity = n.opacity, straight = n.of['ease'] == 'lin';
    final angle = n.n('angle', up ? -90 : down ? 90 : 0), w = size.width, h = size.height;
    for (var k = 0; k < count; k++) {
      final i = _sprite(n.of['sprite']);
      if (i == null) continue;
      final s = n.range('size', 24, 60, least: 0, most: 1200), from = Offset(up || down ? _rnd.nextDouble() * w : -60, up ? h + 60 : down ? -60 : _rnd.nextDouble() * h);
      final a = (angle + (_rnd.nextDouble() - 0.5) * spread) * _d, far = (up || down ? h : w) * 1.25, phase = _rnd.nextDouble() * 2 * math.pi, spin = n.n('spin', 0), rot = n.n('rot', 0), sway = n.n('sway', 30), flap = n.n('flap', 0, least: 0, most: 40);
      _add(n.life(1.1, 1.8), n.delay + _rnd.nextDouble() * window, (c, t, age, _) {
        final e = straight ? t : easeInOut(t) * 0.5 + t * 0.5;
        c.translate(from.dx + math.cos(a) * far * e + math.sin(age * 3 + phase) * sway, from.dy + math.sin(a) * far * e + math.cos(age * 2.4 + phase) * sway);
        c.rotate((rot + spin * age) * _d);
        if (flap > 0) c.scale(0.25 + 0.75 * math.cos(age * flap * math.pi + phase).abs(), 1);
        drawSprite(c, i, s * by, opacity);
      });
    }
  }

  /// A soft ring of colour that sweeps out from the point.
  void _sweep(_Nums n, Offset p) {
    final colour = colourOf(n.of['color']);
    if (colour == null) return;
    final far = size.bottomRight(Offset.zero).distance, width = n.n('width', 90, least: 0, most: 2000), opacity = n.n('opacity', 0.5, least: 0, most: 1);
    _add(n.n('life', 0.9, least: 0.02, most: 6), n.delay, (c, t, _, _) {
      c.drawCircle(p, far * easeInOut(t), Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = colour.withValues(alpha: colour.a * opacity * (1 - t)));
    });
  }
}

/// Lies over the whole app: hears where it is touched, and draws what the theme answers.
class EffectStage extends StatefulWidget {
  const EffectStage({super.key, required this.child});
  final Widget child;
  @override
  State<EffectStage> createState() => _EffectStageState();
}

class _EffectStageState extends State<EffectStage> with SingleTickerProviderStateMixin {
  ThemeEffects get _fx => ThemeEffects.instance;
  Offset? _down;
  int _before = 0;

  @override
  void initState() {
    super.initState();
    _fx._ticker = createTicker(_fx._tick);
  }

  @override
  void dispose() {
    _fx._pieces.clear();
    _fx._ticker?.dispose();
    _fx._ticker = null;
    super.dispose();
  }

  void _up(PointerUpEvent e) {
    final from = _down;
    _down = null;
    _fx.pointer = e.position;
    if (_fx.side == null || from == null || (e.position - from).distance > kTouchSlop) return;
    // What was pressed answers in this same moment. Only when nothing did is it a plain tap.
    scheduleMicrotask(() {
      if (_fx.cues == _before) _fx.cue(ThemeCue.tap, at: e.position);
    });
  }

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    _fx.size = view.physicalSize / view.devicePixelRatio;
    _fx.calm = MediaQuery.maybeDisableAnimationsOf(context) ?? view.platformDispatcher.accessibilityFeatures.disableAnimations;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) {
        _down = _fx.pointer = e.position;
        _before = _fx.cues;
      },
      onPointerUp: _up,
      onPointerCancel: (_) => _down = null,
      onPointerMove: (e) => _fx.pointer = e.position,
      onPointerHover: (e) {
        _fx.pointer = e.position;
        if (_fx.side != null) _fx.cue(ThemeCue.move, at: e.position);
      },
      child: Stack(
        textDirection: TextDirection.ltr,
        fit: StackFit.passthrough,
        children: [
          widget.child,
          Positioned.fill(child: IgnorePointer(child: RepaintBoundary(child: CustomPaint(painter: _StagePainter(_fx))))),
        ],
      ),
    );
  }
}

class _StagePainter extends CustomPainter {
  _StagePainter(this.fx) : super(repaint: fx._frame);
  final ThemeEffects fx;
  @override
  void paint(Canvas canvas, Size size) => fx._paint(canvas);
  @override
  bool shouldRepaint(_StagePainter old) => false;
}
