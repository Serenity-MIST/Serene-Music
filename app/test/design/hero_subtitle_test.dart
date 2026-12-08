// The Made for you hero subtitle is one line with an ellipsis: on a 360 dp phone a long
// artist list used to wrap to a second line that the card clipped in half.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

const _long = 'Akeboshi, Yoko Takahashi and Hikaru Utada';

Future<void> _pump(WidgetTester t, double scale) async {
  t.view.physicalSize = const Size(720, 1600); // 360 x 800 dp
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    builder: (c, child) => MediaQuery(
      data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)),
      child: SereneFit(child: child!),
    ),
    home: const Scaffold(
      body: SingleChildScrollView(child: MadeForYouHero(title: 'Mix', subtitle: _long, cover: SereneCover.north, breathe: false)),
    ),
  ));
  await t.pump(const Duration(milliseconds: 500));
}

void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('hero subtitle is one ellipsised line at text scale $scale', (t) async {
      await _pump(t, scale);
      expect(t.takeException(), isNull);

      final finder = find.text(_long);
      expect(finder, findsOneWidget);
      final para = t.renderObject<RenderParagraph>(finder);
      expect(para.didExceedMaxLines, isTrue);

      final style = para.text.style!;
      final lineHeight = para.textScaler.scale(style.fontSize!) * (style.height ?? 1.4);
      expect(t.getSize(finder).height, lessThanOrEqualTo(lineHeight * 1.5));
      expect(para.size.height, lessThan(lineHeight * 2));
    });
  }
}
