// Fix #8: the "+" on the New playlist cover sits on top of the cover, clearly visible.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  testWidgets('icon cover: the icon is the last layer, above a flat disc, in ink', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Center(child: CoverArt(icon: SereneIcons.plus, gradient: SereneCovers.north, size: 96)),
    ));
    // No painted cover art under the icon.
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CoverPainter), findsNothing);
    final icon = find.byType(SereneIcon);
    expect(icon, findsOneWidget);
    expect(t.widget<SereneIcon>(icon).color, SereneColors.ink);
    expect(t.getSize(icon).width, closeTo(44, 0.01));
    expect(t.getCenter(icon), t.getCenter(find.byType(CoverArt)));
    // Last child of the cover's stack.
    final stack = t.widget<Stack>(find.descendant(of: find.byType(CoverArt), matching: find.byType(Stack)).first);
    final last = stack.children.last;
    expect(last, isA<Center>());
    expect(((last as Center).child) is SereneIcon, isTrue);
  });

  testWidgets('plain painted covers keep their art', (t) async {
    await t.pumpWidget(MaterialApp(home: Center(child: CoverArt(gradient: SereneCovers.north, size: 96))));
    expect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is CoverPainter), findsOneWidget);
  });
}
