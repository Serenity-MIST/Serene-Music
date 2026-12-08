import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import 'support.dart';

Widget _row(int n) => pieceApp(ChipRow(labels: [for (var i = 0; i < n; i++) n < 4 ? 'A$i' : 'Chip number $i'], selected: 0, onSelected: (_) {}), align: Alignment.topCenter);

void main() {
  testWidgets('a row that fits shows no fade', (t) async {
    usePhone(t);
    await t.pumpWidget(_row(2));
    await t.pump();
    await t.pump();
    expect(find.descendant(of: find.byType(ChipRow), matching: find.byType(ShaderMask)), findsNothing);
  });

  testWidgets('a long row fades on the right, then on the left once scrolled, and the last chip reaches the end', (t) async {
    usePhone(t);
    await t.pumpWidget(_row(12));
    await t.pump();
    await t.pump();
    final mask = find.descendant(of: find.byType(ChipRow), matching: find.byType(ShaderMask));
    expect(mask, findsOneWidget, reason: 'more to the right');
    final list = find.descendant(of: find.byType(ChipRow), matching: find.byType(ListView));
    final pos = t.state<ScrollableState>(find.descendant(of: list, matching: find.byType(Scrollable))).position;
    for (var i = 0; i < 4; i++) {
      pos.jumpTo(pos.maxScrollExtent); // the extent is refined as chips are built
      await t.pump();
    }
    expect(mask, findsOneWidget, reason: 'now the left edge fades');
    // The last chip's right edge sits one gutter in from the row's right edge.
    final last = t.getRect(find.text('Chip number 11'));
    expect(last.right, lessThan(t.getRect(find.byType(ChipRow)).right));
    pos.jumpTo(0);
    await t.pump();
    expect(mask, findsOneWidget);
  });
}
