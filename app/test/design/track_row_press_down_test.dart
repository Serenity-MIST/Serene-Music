// TrackRow.onPressDown fires at pointer down; taps and scrolling behave as before.
// TrackRow has no onLongPress, so there is nothing to check there.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<void> _pump(WidgetTester tester, Widget row) => tester.pumpWidget(
      MaterialApp(theme: sereneTheme(), home: Scaffold(body: ListView(children: [row, const SizedBox(height: 2000)]))),
    );

void main() {
  testWidgets('onPressDown fires at pointer down, onTap after up', (tester) async {
    var down = 0, taps = 0;
    await _pump(tester, TrackRow(title: 'Song Title', artist: 'Artist Name', onTap: () => taps++, onPressDown: () => down++));
    final g = await tester.startGesture(tester.getCenter(find.text('Song Title')));
    expect(down, 1);
    expect(taps, 0);
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(down, 1);
    expect(taps, 1);
  });

  testWidgets('a scroll drag fires onPressDown but not onTap', (tester) async {
    var down = 0, taps = 0;
    await _pump(tester, TrackRow(title: 'Song Title', artist: 'Artist Name', onTap: () => taps++, onPressDown: () => down++));
    final g = await tester.startGesture(tester.getCenter(find.text('Song Title')));
    expect(down, 1);
    await g.moveBy(const Offset(0, -200));
    await tester.pump();
    await g.moveBy(const Offset(0, -200));
    await g.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(down, 1);
    expect(taps, 0);
  });

  testWidgets('null onPressDown adds no Listener', (tester) async {
    await _pump(tester, TrackRow(title: 'Song Title', artist: 'Artist Name', onTap: () {}));
    final without = find.byType(Listener).evaluate().length;
    await _pump(tester, TrackRow(title: 'Song Title', artist: 'Artist Name', onTap: () {}, onPressDown: () {}));
    final withIt = find.byType(Listener).evaluate().length;
    expect(withIt, without + 1);
  });
}
