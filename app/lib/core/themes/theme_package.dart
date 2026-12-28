/// A theme someone made: colours, pictures, letters and recipes for effects. Anything it
/// asks for that is not on the list here is left out. It may bring one file of code for its
/// own animations, which only ever runs in the locked box.
library;

import 'dart:convert';

import 'package:flutter/painting.dart';

import '../../design/theme/skin.dart';

/// Why a theme cannot be used, in words for the user.
class ThemeProblem implements Exception {
  const ThemeProblem(this.words);
  final String words;
  @override
  String toString() => words;
}

/// The most a theme may weigh.
class ThemeLimits {
  ThemeLimits._();
  static const code = 256 * 1024, json = 1024 * 1024, file = 4 * 1024 * 1024, all = 24 * 1024 * 1024, files = 300;
}

/// Pictures a theme can put in the app's own places.
enum ThemeArt { mark, heartOn, heartOff, thumb, ring, playing, heroFront, panel, barEdge, selected }

/// Everything that can happen on the screen that a theme may answer.
enum ThemeCue { tap, play, pause, like, unlike, song, next, prev, shuffle, tab, page, drag, drop, move, theme, mode }

/// One step of an effect: its kind and its numbers, as written in the theme.
class EffectLayer {
  const EffectLayer(this.kind, this.of);
  final String kind;
  final Map<String, Object?> of;
}

/// Many drawings in one picture, played one after another: a ribbon that curls, a curtain
/// that opens. Rows of [across], from the top left.
class Film {
  const Film(this.path, this.frames, this.across);
  final String path;
  final int frames, across;
  int get down => (frames / across).ceil();
}

class Effect {
  const Effect(this.layers, {this.every = 70, this.distance = 14});
  final List<EffectLayer> layers;

  /// For what follows the finger: how often and how far apart, in ms and pixels.
  final double every, distance;
}

/// The light or the dark side of a theme.
class ThemeSide {
  const ThemeSide({required this.name, required this.skin, required this.scene, required this.art, required this.sprites, this.films = const {}, required this.effects, required this.launch, this.edge = 12});
  final String name;

  /// How high the player bar's edge is.
  final double edge;
  final Skin skin;

  /// The big picture on Home, as a path inside the theme.
  final String? scene;
  final Map<ThemeArt, String> art;
  final Map<String, String> sprites;
  final Map<String, Film> films;

  /// By name; a [ThemeCue]'s name, or one only the opening uses.
  final Map<String, Effect> effects;

  /// The opening animation as written; null when the theme has none.
  final Map<String, Object?>? launch;
}

/// What a version of a theme changed.
class ThemeChange {
  const ThemeChange(this.version, this.text);
  final String version, text;
}

class ThemePackage {
  const ThemePackage({required this.id, required this.name, required this.author, required this.version, required this.about, this.changes = const [], this.code, required this.dark, required this.light, required this.icon, required this.fonts, required this.files});

  /// The folder it is kept in.
  final String id;
  final String name, author, version, about;

  /// Its own animations, as a file of code for the locked box (`ThemeCode`).
  final String? code;

  /// Newest first.
  final List<ThemeChange> changes;

  /// What is new for someone who has version [have]. A list that never names [have]
  /// tells only about the newest.
  List<ThemeChange> since(String have) {
    final i = changes.indexWhere((c) => c.version == have);
    return changes.take(i < 0 ? 1 : i).toList();
  }

  /// At least one of them is there.
  final ThemeSide? dark, light;

  /// Its picture in the list.
  final String? icon;

  /// Family name to font file.
  final Map<String, String> fonts;

  /// Every file it uses.
  final Set<String> files;

  ThemeSide side({required bool light}) => (light ? this.light ?? dark : dark ?? this.light)!;
  bool get bothSides => dark != null && light != null;

  static const format = 1;
  static final _path = RegExp(r'^(?:[A-Za-z0-9_-][A-Za-z0-9_.-]*/){0,4}[A-Za-z0-9_-][A-Za-z0-9_.-]*\.(svg|webp|png|jpg|jpeg|ttf|otf)$');
  static const _kinds = {'burst', 'stamp', 'bloom', 'ring', 'glow', 'beam', 'flock', 'sweep'};

  factory ThemePackage.read(String text) {
    if (text.length > ThemeLimits.json) throw const ThemeProblem('This theme is too big.');
    final Object? all;
    try {
      all = jsonDecode(text);
    } catch (_) {
      throw const ThemeProblem('This theme is damaged, so it cannot be read.');
    }
    if (all is! Map<String, Object?>) throw const ThemeProblem('This is not a Serene theme.');
    final Map<String, Object?> raw = all;
    final f = raw['format'];
    if (f is! int) throw const ThemeProblem('This is not a Serene theme.');
    if (f > format) throw const ThemeProblem('This theme needs a newer Serene.');
    final id = raw['id'];
    if (id is! String || !RegExp(r'^[a-z0-9][a-z0-9-]{0,40}$').hasMatch(id)) throw const ThemeProblem('This theme has no proper id.');
    final files = <String>{};
    String? file(Object? v, {bool font = false}) {
      if (v is! String) return null;
      final p = v.startsWith('./') ? v.substring(2) : v;
      if (!_path.hasMatch(p) || p.contains('..') || font != (p.endsWith('.ttf') || p.endsWith('.otf'))) return null;
      files.add(p);
      if (files.length > ThemeLimits.files) throw const ThemeProblem('This theme has too many files.');
      return p;
    }

    String words(Object? v, String or, int most) => v is String && v.trim().isNotEmpty ? (v.trim().length > most ? '${v.trim().substring(0, most)}…' : v.trim()) : or;
    Map<String, Object?> map(Object? v) => v is Map<String, Object?> ? v : const {};

    final fonts = <String, String>{};
    for (final e in map(raw['fonts']).entries.take(4)) {
      final p = file(e.value, font: true);
      if (p != null) fonts[e.key] = p;
    }
    final modes = map(raw['modes']), shape = map(raw['shape']);

    ThemeSide? side(String key) {
      if (modes[key] is! Map<String, Object?>) return null;
      final m = map(modes[key]);
      final skin = _skin(id, map(m['vars']), shape, fonts, light: key == 'light');
      final art = <ThemeArt, String>{}, sprites = <String, String>{}, films = <String, Film>{}, effects = <String, Effect>{};
      for (final from in [map(raw['art']), map(m['art'])]) {
        for (final a in ThemeArt.values) {
          final p = file(from[a.name]);
          if (p != null) art[a] = p;
        }
      }
      for (final from in [map(raw['sprites']), map(m['sprites'])]) {
        for (final e in from.entries) {
          if (e.value case {'film': final path, 'frames': final int n, 'across': final int w} when n > 0 && n <= 64 && w > 0 && w <= n) {
            final p = file(path);
            if (p != null && !p.endsWith('.svg')) films[e.key] = Film(p, n, w);
            continue;
          }
          final p = file(e.value);
          if (p != null) sprites[e.key] = p;
        }
      }
      final recipes = {...map(raw['effects']), ...map(m['effects'])};
      for (final e in recipes.entries) {
        final fx = _effect(e.value is String ? recipes[e.value] : e.value);
        if (fx != null) effects[e.key] = fx;
      }
      final launch = map(m['launch'] ?? raw['launch']);
      for (final i in launch['items'] is List ? launch['items']! as List : const []) {
        if (i is Map<String, Object?> && i['sprite'] is String && !sprites.containsKey(i['sprite'])) {
          final p = file(i['sprite']);
          if (p != null) sprites[i['sprite']! as String] = p;
        }
      }
      return ThemeSide(name: words(m['name'], key == 'light' ? 'Light' : 'Dark', 40), skin: skin, scene: file(m['scene']), art: art, sprites: sprites, films: films, effects: effects, launch: launch.isEmpty ? null : launch, edge: (double.tryParse('${shape['edgeH'] ?? 12}'.replaceAll('px', '')) ?? 12).clamp(2, 40).toDouble());
    }

    final dark = side('dark'), light = side('light');
    if (dark == null && light == null) throw const ThemeProblem('This theme has no colours in it.');
    final code = raw['code'] is String && RegExp(r'^(?:\./)?[A-Za-z0-9_-]+\.js$').hasMatch(raw['code']! as String) ? (raw['code']! as String).replaceFirst('./', '') : null;
    if (code != null) files.add(code);
    final icons = raw['icons'];
    final first = raw['icon'] ?? (icons is List && icons.isNotEmpty && icons.first is List ? (icons.first as List).firstOrNull : null);
    return ThemePackage(
      id: id,
      name: words(raw['name'], id, 40),
      author: words(raw['author'], '', 60),
      version: words(raw['version'], '1', 20),
      about: words(raw['about'] ?? raw['lead'], '', 240),
      changes: [
        if (raw['changes'] case final List<Object?> all)
          for (final c in all.whereType<Map<String, Object?>>().take(20))
            if (words(c['text'], '', 600) case final String t when t.isNotEmpty) ThemeChange(words(c['version'], '1', 20), t),
      ],
      code: code,
      dark: dark,
      light: light,
      icon: file(first),
      fonts: fonts,
      files: files,
    );
  }

  static Effect? _effect(Object? v) {
    var every = 70.0, distance = 14.0;
    if (v is Map<String, Object?>) {
      if (v['every'] is num) every = (v['every']! as num).toDouble().clamp(16, 2000);
      if (v['distance'] is num) distance = (v['distance']! as num).toDouble().clamp(1, 500);
      v = v['layers'];
    }
    if (v is! List) return null;
    final layers = [
      for (final l in v.take(24))
        if (l is Map<String, Object?> && _kinds.contains(l['type'])) EffectLayer(l['type']! as String, l),
    ];
    return layers.isEmpty ? null : Effect(layers, every: every, distance: distance);
  }

  /// Words must stay readable whatever a theme asks for.
  static Skin _skin(String id, Map<String, Object?> v, Map<String, Object?> shape, Map<String, String> fonts, {required bool light}) {
    Color? c(String k) => colourOf(v[k]);
    final bg = c('bg') ?? (light ? const Color(0xFFF4F4F6) : const Color(0xFF0B0D10));
    final panel = c('panel') ?? bg, card = c('card') ?? Color.lerp(panel, light ? const Color(0xFF000000) : const Color(0xFFFFFFFF), 0.06)!;
    final card2 = c('card2') ?? Color.lerp(card, light ? const Color(0xFF000000) : const Color(0xFFFFFFFF), 0.07)!;
    final wash = c('wash') ?? card2, bar = c('bar') ?? card;
    final under = [bg, panel, card, wash, bar];
    final plain = light ? const Color(0xFF14161A) : const Color(0xFFF4F1EA);
    Color words(Color? want, Color or, double least) => want != null && under.every((b) => contrast(want, b) >= least) ? want : or;
    final ink = words(c('ink'), plain, 4.5);
    final ink2 = words(c('ink2'), Color.lerp(ink, panel, 0.25)!, 4.5), ink3 = words(c('ink3'), ink2, 3);
    final on = c('on') ?? ink;
    final wantOnInk = c('onink');
    final onInk = wantOnInk != null && contrast(wantOnInk, on) >= 4.5 ? wantOnInk : (contrast(const Color(0xFF0B0D10), on) >= contrast(const Color(0xFFFFFFFF), on) ? const Color(0xFF0B0D10) : const Color(0xFFFFFFFF));
    final face = '${v['face'] ?? shape['title'] ?? ''}'.split(',').first.replaceAll(RegExp('[\'"]'), '').trim();
    double? px(String k) => double.tryParse('${shape[k] ?? ''}'.replaceAll('px', ''))?.clamp(0, 60).toDouble();
    final weight = int.tryParse('${shape['titleWeight'] ?? 700}') ?? 700;
    return Skin(
      light: light,
      bg: bg,
      wash: wash,
      panel: panel,
      card: card,
      card2: card2,
      bar: bar,
      ink: ink,
      ink2: ink2,
      ink3: ink3,
      on: on,
      onInk: onInk,
      hot: words(c('hot'), under.every((b) => contrast(on, b) >= 4.5) ? on : ink, 4.5),
      gold: c('gold') ?? on,
      line: c('line') ?? card2,
      dim: c('dim') ?? card2,
      titleFont: fonts.containsKey(face) ? familyFor(id, face) : null,
      titleWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
      titleSpace: (double.tryParse('${shape['titleSpace'] ?? 0}'.replaceAll('em', '')) ?? 0).clamp(-0.1, 0.1),
      heroRadius: px('rHero'),
      panelRadius: px('rPanel'),
      cardRadius: px('rCard'),
    );
  }

  /// A theme's fonts are its own, so two themes may use the same name.
  static String familyFor(String id, String face) => 'theme $id $face';
}

/// `#rgb`, `#rrggbb`, `#rrggbbaa` or `rgb(…)`; null for anything else.
Color? colourOf(Object? v) {
  if (v is! String) return null;
  final t = v.trim();
  final h = RegExp(r'^#([0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$').firstMatch(t)?[1];
  if (h != null) {
    final s = h.length == 3 ? h.split('').map((c) => '$c$c').join() : h;
    final n = int.parse(s, radix: 16);
    return s.length == 8 ? Color((n & 0xFF) << 24 | n >> 8) : Color(0xFF000000 | n);
  }
  final m = RegExp(r'^rgba?\(([^)]+)\)$').firstMatch(t);
  if (m == null) return null;
  final p = m[1]!.split(RegExp(r'[\s,/]+')).where((x) => x.isNotEmpty).toList();
  if (p.length < 3) return null;
  final n = [for (final x in p) x.endsWith('%') ? (double.tryParse(x.substring(0, x.length - 1)) ?? 0) / 100 : double.tryParse(x) ?? 0];
  int byte(double x) => x.round().clamp(0, 255);
  return Color.fromARGB(p.length > 3 ? byte(n[3] * 255) : 255, byte(n[0]), byte(n[1]), byte(n[2]));
}

double contrast(Color a, Color b) {
  final x = Color.alphaBlend(a, b).computeLuminance(), y = b.computeLuminance();
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}
