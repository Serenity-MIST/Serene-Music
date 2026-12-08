import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/widgets/fast_scroll.dart';

Future<void> _pump(WidgetTester tester, ScrollController c, {String Function(int)? labelFor}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SereneFastScroll(
          controller: c,
          itemExtent: 56,
          itemCount: 30,
          labelFor: labelFor,
          child: ListView.builder(controller: c, itemExtent: 56, itemCount: 30, itemBuilder: (_, i) => Text('Row $i')),
        ),
      ),
    ),
  );
  // Scroll a little so the thumb fades in (a hidden thumb has no semantics).
  await tester.drag(find.byType(ListView), const Offset(0, -200));
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

SemanticsNode _thumb(WidgetTester tester) => tester.getSemantics(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Fast scroll'));

void main() {
  testWidgets('thumb semantics carry value, increasedValue and decreasedValue (percent)', (tester) async {
    final handle = tester.ensureSemantics();
    final c = ScrollController();
    addTearDown(c.dispose);
    await _pump(tester, c);
    expect(tester.takeException(), isNull);
    final n = _thumb(tester);
    final data = n.getSemanticsData();
    expect(data.value, isNotEmpty);
    expect(data.value, endsWith('%'));
    expect(data.increasedValue, isNotEmpty);
    expect(data.decreasedValue, isNotEmpty);
    handle.dispose();
  });

  testWidgets('thumb value is the section letter when there is one', (tester) async {
    final handle = tester.ensureSemantics();
    final c = ScrollController();
    addTearDown(c.dispose);
    await _pump(tester, c, labelFor: (i) => String.fromCharCode(65 + i % 26));
    expect(tester.takeException(), isNull);
    final n = _thumb(tester);
    final data = n.getSemanticsData();
    expect(data.value, matches(RegExp(r'^[A-Z]$')));
    expect(data.increasedValue, matches(RegExp(r'^[A-Z]$')));
    expect(data.decreasedValue, matches(RegExp(r'^[A-Z]$')));
    handle.dispose();
  });
}
