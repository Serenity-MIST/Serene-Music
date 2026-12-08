@Tags(['screens'])
@Timeout(Duration(minutes: 3))
library;

/// Pictures only: three cleaner looks for the repeat button's "one" and "count"
/// states, drawn from the same tokens ModeToggle uses. The shipped widget is
/// not touched. Writes `build/screens/playing/repeat-options/*.png`.
///
/// Run alone:  flutter test test/ui/playing/repeat_badge_options_test.dart --concurrency=2

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/icons.dart' show PIcon, PIcons;

import 'fixtures.dart' show loadInter, useMockupView;

const _dpr = 2.7;
const _outDir = 'build/screens/playing/repeat-options';

enum _State { off, all, one, count }

String _stateName(_State s) => switch (s) {
      _State.off => 'Off',
      _State.all => 'Repeat all',
      _State.one => 'Repeat one',
      _State.count => 'Repeat ×3',
    };

/// Same glyph size, colours and tap-target as ModeToggle.
final double _glyph = dp(56);
final double _target = dp(56 + 40);

Color _iconColour(_State s) => s == _State.off ? SereneColors.ink2 : SereneColors.amber;

Widget _icon(_State s, [double? size]) => PIcon(PIcons.repeat, size: size ?? _glyph, color: _iconColour(s));

TextStyle _num(double size, Color c) => SereneType.caption.copyWith(color: c, fontWeight: FontWeight.w700, fontSize: size, height: 1).tabular;

/// 1: the number sits inside the loop.
Widget _opt1(_State s) {
  final text = switch (s) { _State.one => '1', _State.count => '3', _ => null };
  // The loop is small at 56 px, so this option draws the icon a little larger (72 px)
  // to give the number room; the number is tucked into the empty middle.
  final big = dp(72);
  return OverflowBox(
    maxWidth: big,
    maxHeight: big,
    child: Stack(alignment: Alignment.center, children: [
      _icon(s, big),
      if (text != null) Text(text, style: _num(big * 0.3, SereneColors.amber)),
    ]),
  );
}

/// 2: amber icon, a small dot under it (one dot for one, three for a count).
Widget _opt2(_State s) {
  final dots = switch (s) { _State.one => 1, _State.count => 3, _ => 0 };
  final d = dp(9);
  return Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
    _icon(s),
    Positioned(
      bottom: -dp(20),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        for (var i = 0; i < dots; i++)
          Container(
            width: d,
            height: d,
            margin: EdgeInsets.symmetric(horizontal: dp(4)),
            decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.amber),
          ),
      ]),
    ),
  ]);
}

/// 3: a small filled amber pill tucked under the icon, holding the number.
Widget _opt3(_State s) {
  final text = switch (s) { _State.one => '1', _State.count => '×3', _ => null };
  return Stack(alignment: Alignment.center, clipBehavior: Clip.none, children: [
    _icon(s),
    if (text != null)
      Positioned(
        bottom: -dp(30),
        child: Container(
          constraints: BoxConstraints(minWidth: dp(36)),
          padding: EdgeInsets.symmetric(horizontal: dp(12), vertical: dp(5)),
          alignment: Alignment.center,
          decoration: BoxDecoration(color: SereneColors.amber, borderRadius: BorderRadius.circular(dp(30))),
          child: Text(text, style: _num(dp(26), SereneColors.ground)),
        ),
      ),
  ]);
}

Widget _row(Widget Function(_State) build) => Row(children: [
      for (final s in _State.values)
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: _target, height: _target + dp(30), child: Align(alignment: const Alignment(0, -0.35), child: SizedBox(width: _glyph, height: _glyph, child: build(s)))),
            SizedBox(height: dp(10)),
            Text(_stateName(s), style: SereneType.caption.copyWith(color: SereneColors.ink3, fontSize: dp(28))),
          ]),
        ),
    ]);

Widget _titleText(String t) => Text(t, style: SereneType.caption.copyWith(color: SereneColors.ink, fontWeight: FontWeight.w700, fontSize: dp(34)));

Widget _panel(List<Widget> children, double height) => ColoredBox(
      color: SereneColors.ground,
      child: SizedBox(
        width: dp(1080),
        height: height,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: dp(50), vertical: dp(44)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: children),
        ),
      ),
    );

Widget _single(String title, Widget Function(_State) b) => _panel([_titleText(title), _row(b)], dp(420));

Widget _compare() => _panel([
      _titleText('1 · number in icon'),
      _row(_opt1),
      _titleText('2 · dot'),
      _row(_opt2),
      _titleText('3 · pill'),
      _row(_opt3),
    ], dp(1250));

void main() {
  setUpAll(() async {
    await loadInter();
    // The repeat glyph is a Lucide font icon; load the real font so it draws.
    final ttf = File('${Platform.environment['LOCALAPPDATA']}/Pub/Cache/hosted/pub.dev/lucide_icons_flutter-4.0.5/assets/lucide.ttf').readAsBytesSync();
    final l = FontLoader('packages/lucide_icons_flutter/Lucide')..addFont(Future.value(ByteData.view(ttf.buffer)));
    await l.load();
  });

  Future<void> shoot(WidgetTester t, Widget w, String name) async {
    useMockupView(t);
    final key = GlobalKey();
    await t.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: sereneTheme(),
      home: Material(
        color: SereneColors.ground,
        child: Align(alignment: Alignment.topLeft, child: RepaintBoundary(key: key, child: w)),
      ),
    ));
    for (var i = 0; i < 14; i++) {
      await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await t.pump(const Duration(milliseconds: 100));
    }
    await t.runAsync(() async {
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final img = await b.toImage(pixelRatio: _dpr);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      Directory(_outDir).createSync(recursive: true);
      File('$_outDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    });
    expect(File('$_outDir/$name.png').existsSync(), isTrue);
  }

  testWidgets('option1', (t) => shoot(t, _single('1 · number in icon', _opt1), 'option1'));
  testWidgets('option2', (t) => shoot(t, _single('2 · dot', _opt2), 'option2'));
  testWidgets('option3', (t) => shoot(t, _single('3 · pill', _opt3), 'option3'));
  testWidgets('compare', (t) => shoot(t, _compare(), 'compare'));
}
