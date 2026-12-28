// A theme's own code: what it draws reaches the screen, the recipes keep the rest, and code
// that is stopped leaves the theme working. With the core built, the real box is tried too:
//   (cd ../core && cargo build -p serene-api)
//   SERENE_CORE=../core/target/debug/libserene_api.so flutter test test/design/theme/code_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart' show ExternalLibrary;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/generated/frb_generated.dart';
import 'package:serene_music/core/bridge/generated/theme_api.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/design/theme/code.dart';
import 'package:serene_music/design/theme/effects.dart';

import '../../core/themes/theme_files.dart';

final _core = Platform.environment['SERENE_CORE'];

ThemeBoxFrame _frame(List<double> ops, {List<String> words = const [], bool busy = true, String closed = '', bool hangs = false}) => ThemeBoxFrame(ops: Float64List.fromList(ops), words: words, busy: busy, closed: closed, hangs: hangs);

void main() {
  final fx = ThemeEffects.instance, edge = GlobalKey();
  tearDown(() => fx
    ..clear()
    ..code = null
    ..side = null);

  Future<void> stage(WidgetTester t) => t.pumpWidget(MaterialApp(home: RepaintBoundary(key: edge, child: const EffectStage(child: ColoredBox(color: Color(0xFF000000), child: SizedBox.expand())))));

  Future<Color> at(WidgetTester t, int x, int y) async {
    final b = edge.currentContext!.findRenderObject()! as RenderRepaintBoundary, w = b.size.width.toInt();
    final p = (await t.runAsync(() async => (await (await b.toImage()).toByteData())!))!, i = (y * w + x) * 4;
    return Color.fromARGB(255, p.getUint8(i), p.getUint8(i + 1), p.getUint8(i + 2));
  }

  testWidgets('what the code draws is on the screen, and it is asked only while it moves', (t) async {
    await stage(t);
    final asked = <Map<String, Object?>>[];
    var left = 3;
    fx
      ..side = packageOf(themeJson()).dark
      ..code = ThemeCode(answers: {'tab'}, sprites: const [], ask: (i) async {
        asked.add(jsonDecode(i) as Map<String, Object?>);
        return left-- > 0 ? _frame([2, 200, 200, 30, 0xFFFF0000.toDouble(), 0, 1, 0, 5, 0xFF00FF00.toDouble(), 10, 0, 0, 1, 0, 2, 0, 300, 400, 300]) : _frame([], busy: false);
      });
    await t.pump(const Duration(seconds: 1));
    expect(asked, isEmpty);
    fx.cue(ThemeCue.tab, at: const Offset(200, 200));
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 16));
    expect(((asked.first['events']! as List).single as Map)['name'], 'tab');
    expect(await at(t, 200, 200), const Color(0xFFFF0000));
    expect(await at(t, 100, 300), const Color(0xFF00FF00));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(await at(t, 200, 200), const Color(0xFF000000));
    final n = asked.length;
    await t.pump(const Duration(seconds: 1));
    expect(asked.length, n, reason: 'at rest it costs nothing');
    expect(fx.pieces, 0);
  });

  testWidgets('what the code does not answer is a recipe, and it can play recipes itself', (t) async {
    await stage(t);
    var asked = 0;
    fx
      ..side = packageOf(themeJson(more: {
        'effects': {
          'like': [
            {'type': 'glow', 'color': '#ffffff', 'life': 0.5},
          ],
        },
      })).dark
      ..code = ThemeCode(answers: {'tab'}, sprites: const [], ask: (_) async {
        asked++;
        return _frame([9, 0, 10, 10], words: ['like'], busy: false);
      });
    fx.cue(ThemeCue.like, at: const Offset(9, 9));
    await t.pump(const Duration(milliseconds: 16));
    expect((asked, fx.pieces), (0, 1));
    fx.clear();
    fx.cue(ThemeCue.tab, at: const Offset(9, 9));
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 16));
    expect(asked, 1);
    expect(fx.pieces, greaterThan(0));
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('numbers that make no sense are not drawn and break nothing', (t) async {
    await stage(t);
    for (final bad in <List<double>>[
      [99, 1, 2, 3],
      [1, 500, 1, 1, 1, 0, 1, 0, 1, 1, -1],
      [5, 0, 0, 0, 0, 1, 0, 1e9, 1, 2],
      [7, 1, 1, 0, 1, 1],
      [8, 8, 8],
      [2, 1],
      [6, 7, 1, 1, 20, 0, 1, 700, 0],
      [2, double.nan, double.infinity, 1e300, 0, 1e300, 5, 900],
    ]) {
      fx
        ..side = packageOf(themeJson()).dark
        ..code = ThemeCode(answers: {'tab'}, sprites: const ['petal'], ask: (_) async => _frame(bad));
      fx.cue(ThemeCue.tab, at: const Offset(9, 9));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(t.takeException(), isNull, reason: '$bad');
      expect(await at(t, 700, 500), const Color(0xFF000000));
    }
  });

  testWidgets('code that is stopped says why once and leaves the screen alone', (t) async {
    await stage(t);
    final said = <(String, bool)>[];
    fx
      ..side = packageOf(themeJson()).dark
      ..code = ThemeCode(answers: {'tab'}, sprites: const [], closed: (why, hangs) => said.add((why, hangs)), ask: (_) async => _frame([], closed: 'too heavy', hangs: true));
    for (var i = 0; i < 3; i++) {
      fx.cue(ThemeCue.tab, at: const Offset(9, 9));
      await t.pump(const Duration(milliseconds: 16));
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(said, [('too heavy', true)]);
  });

  testWidgets('the real box draws what a theme wrote', (t) async {
    await t.runAsync(() => RustLib.init(externalLibrary: ExternalLibrary.open(_core!)));
    await stage(t);
    final side = packageOf(themeJson()).dark!;
    final code = (await t.runAsync(() => ThemeCode.open("serene.on('tab', (e) => serene.animate(0.5, (pen, t) => pen.circle(e.x, e.y, 40, serene.dark ? '#ff0000' : '#0000ff')));", side: side, light: false, phone: true)))!;
    expect(code.answers, {'tab'});
    fx
      ..side = side
      ..code = code
      ..cue(ThemeCue.tab, at: const Offset(200, 200));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 16));
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await t.pump(const Duration(milliseconds: 1));
    expect(await at(t, 200, 200), const Color(0xFFFF0000));
    await expectLater(t.runAsync(() => ThemeCode.open('nope(', side: side, light: false, phone: true)), completes);
    t.takeException();
    fx.clear();
  }, skip: _core == null);
}

