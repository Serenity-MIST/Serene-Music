import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import 'support.dart';

const _extent = 60.0;
const _count = 200;
String _letter(int i) => String.fromCharCode(65 + i ~/ 10);

final _thumb = find.byKey(const Key('sereneFastScrollThumb'));
final _bubble = find.byKey(const Key('sereneFastScrollBubble'));

double _opacity(WidgetTester t) {
  if (_thumb.evaluate().isEmpty) return 0;
  return t.widget<Opacity>(find.ancestor(of: _thumb, matching: find.byType(Opacity)).first).opacity;
}

String? _bubbleText(WidgetTester t) => _bubble.evaluate().isEmpty ? null : t.widget<Text>(find.descendant(of: _bubble, matching: find.byType(Text))).data;

Widget _list(ScrollController c, {bool reduced = false, String Function(double)? byOffset, bool withLabels = true}) => pieceApp(
      SizedBox(
        height: 600,
        width: 400,
        child: SereneFastScroll(
          controller: c,
          itemExtent: _extent,
          itemCount: _count,
          labelFor: withLabels && byOffset == null ? _letter : null,
          labelForOffset: byOffset,
          child: ListView.builder(controller: c, itemExtent: _extent, itemCount: _count, itemBuilder: (_, i) => Text('row $i')),
        ),
      ),
      reduced: reduced,
    );

Future<void> _wake(WidgetTester t, ScrollController c, [double to = 10]) async {
  c.jumpTo(to);
  await t.pump();
  await t.pump(const Duration(milliseconds: 250));
}

void main() {
  test('indexAt: exact for a fixed extent, an estimate otherwise, always in range', () {
    expect(SereneFastScroll.indexAt(offset: 125, maxExtent: 1000, itemExtent: 50, itemCount: 100), 2);
    expect(SereneFastScroll.indexAt(offset: 99999, maxExtent: 1000, itemExtent: 50, itemCount: 100), 99);
    expect(SereneFastScroll.indexAt(offset: -20, maxExtent: 1000, itemExtent: 50, itemCount: 100), 0);
    expect(SereneFastScroll.indexAt(offset: 500, maxExtent: 1000, itemCount: 101), 50);
    expect(SereneFastScroll.indexAt(offset: 1000, maxExtent: 1000, itemCount: 101), 100);
    expect(SereneFastScroll.indexAt(offset: 0, maxExtent: 0, itemCount: 101), 0);
  });

  testWidgets('builds, and the thumb is hidden until the list moves', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c));
    expect(find.text('row 0'), findsOneWidget);
    expect(_opacity(t), 0);
  });

  testWidgets('shows while scrolling, stays 1.2 s after it stops, then fades out', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c));
    c.jumpTo(300);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(_opacity(t), closeTo(SereneMotion.enter.transform(0.5), 0.01), reason: 'fading in over 200 ms');
    await t.pump(const Duration(milliseconds: 100));
    expect(_opacity(t), closeTo(1, 0.001));
    await t.pump(const Duration(milliseconds: 1000));
    expect(_opacity(t), 1, reason: 'still there 1.1 s after the scroll stopped');
    // The 1.2 s timer has just fired; the fade out takes 133 ms, so it is gone within
    // 200 ms, passing through in-between values on the way.
    final seen = <double>[];
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 20));
      seen.add(_opacity(t));
    }
    // ignore: avoid_print
    print('fade out: $seen');
    expect(seen.last, 0, reason: 'gone within 200 ms of the timer');
    expect(seen.any((v) => v > 0 && v < 1), isTrue, reason: 'it fades, it does not cut');
    expect([for (var i = 1; i < seen.length; i++) seen[i] <= seen[i - 1]].every((b) => b), isTrue, reason: 'only ever fading');
  });

  testWidgets('more scrolling keeps it up', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c));
    await _wake(t, c, 100);
    await t.pump(const Duration(milliseconds: 1000));
    c.jumpTo(400);
    await t.pump();
    await t.pump(const Duration(milliseconds: 1000));
    expect(_opacity(t), 1);
  });

  testWidgets('remove animations: shows and hides with no fade', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c, reduced: true));
    c.jumpTo(300);
    await t.pump();
    expect(_opacity(t), 1);
    await t.pump(const Duration(milliseconds: 1199));
    expect(_opacity(t), 1);
    await t.pump(const Duration(milliseconds: 2));
    await t.pump();
    expect(_opacity(t), 0);
  });

  testWidgets('touch target is 48 real dp wide', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c));
    await _wake(t, c);
    final s = t.getSize(_thumb);
    expect(s.width, closeTo(minTapLayout, 0.01));
    expect(s.height, greaterThanOrEqualTo(minTapLayout - 0.01));
  });

  testWidgets('thumb follows the list and sits at the bottom at the end', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c));
    await _wake(t, c, 0);
    final top0 = t.getTopLeft(_thumb).dy;
    c.jumpTo(c.position.maxScrollExtent / 2);
    await t.pump();
    final mid = t.getTopLeft(_thumb).dy;
    c.jumpTo(c.position.maxScrollExtent);
    await t.pump();
    final end = t.getBottomLeft(_thumb).dy;
    expect(mid, greaterThan(top0 + 100));
    final listBottom = t.getBottomLeft(find.byType(ListView)).dy;
    expect(end, closeTo(listBottom, 0.5));
  });

  testWidgets('dragging the thumb scrolls the list, shows the label, ticks on each change, and the bubble leaves after', (t) async {
    usePhone(t);
    final haptics = recordHaptics(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c));
    await _wake(t, c, 10);
    expect(_bubble, findsNothing, reason: 'no bubble before a drag');
    final g = await t.startGesture(t.getCenter(_thumb));
    await t.pump();
    // Slop first, so the drag has begun before the counted steps.
    await g.moveBy(const Offset(0, 25));
    await t.pump();
    expect(haptics.where((h) => h == 'HapticFeedbackType.mediumImpact').length, 1, reason: 'dragStart once');
    await t.pump(const Duration(milliseconds: 100));
    expect(_bubble, findsOneWidget);
    final start = c.offset;
    final shown = <String?>[_bubbleText(t)];
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(0, 25));
      await t.pump();
      shown.add(_bubbleText(t));
    }
    expect(c.offset, greaterThan(start + 1000), reason: 'the list followed the thumb');
    expect(shown.first, isNotNull);
    // Every change of the label, counting from 'A' (where the list was), is one tick.
    final seq = ['A', ...shown];
    final changes = [for (var i = 1; i < seq.length; i++) if (seq[i] != seq[i - 1]) 1].length;
    expect(changes, greaterThan(2));
    expect(haptics.where((h) => h == 'HapticFeedbackType.selectionClick').length, changes);
    // The label is the right one for where the list is.
    expect(shown.last, _letter((c.offset / _extent).floor()));
    await g.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 150));
    expect(_bubble, findsNothing, reason: 'bubble fades out after the drag');
    expect(_opacity(t), 1, reason: 'thumb stays, then leaves 1.2 s later');
    await t.pump(const Duration(milliseconds: 1250));
    await t.pump(const Duration(milliseconds: 300));
    expect(_opacity(t), 0);
  });

  testWidgets('labelForOffset is used when given', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c, byOffset: (o) => 'Y${o.round() ~/ 1000}'));
    await _wake(t, c, 10);
    final g = await t.startGesture(t.getCenter(_thumb));
    await g.moveBy(const Offset(0, 25));
    await t.pump();
    await g.moveBy(const Offset(0, 25));
    await t.pump(const Duration(milliseconds: 100));
    expect(_bubbleText(t), startsWith('Y'));
    await g.up();
    await t.pump(const Duration(milliseconds: 1600));
  });

  testWidgets('no label function: no bubble', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(_list(c, withLabels: false));
    await _wake(t, c, 10);
    final g = await t.startGesture(t.getCenter(_thumb));
    await g.moveBy(const Offset(0, 25));
    await t.pump();
    await g.moveBy(const Offset(0, 25));
    await t.pump();
    expect(_bubble, findsNothing);
    await g.up();
    await t.pump(const Duration(milliseconds: 1600));
  });

  testWidgets('a short list that does not scroll shows nothing', (t) async {
    usePhone(t);
    final c = ScrollController();
    addTearDown(c.dispose);
    await t.pumpWidget(pieceApp(SizedBox(
      height: 600,
      width: 400,
      child: SereneFastScroll(controller: c, itemExtent: _extent, itemCount: 3, labelFor: _letter, child: ListView.builder(controller: c, itemExtent: _extent, itemCount: 3, itemBuilder: (_, i) => Text('row $i'))),
    )));
    await t.drag(find.byType(ListView), const Offset(0, -50));
    await t.pump(const Duration(milliseconds: 300));
    expect(_thumb, findsNothing);
  });
}

