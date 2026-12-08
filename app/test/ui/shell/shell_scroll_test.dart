// Tap the active tab: pop to the tab root first, otherwise glide the list to the top.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/shell/scroll_top.dart';
import 'package:serene_music/ui/mobile/shell/shell.dart';

class _Long extends StatelessWidget {
  const _Long();
  @override
  Widget build(BuildContext context) => Material(child: ListView.builder(itemCount: 400, itemBuilder: (_, i) => SizedBox(height: 60, child: Text('row $i'))));
}

Future<void> pumpShell(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.7;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [shellHasTrackProvider.overrideWithValue(false)],
    child: MaterialApp(
      theme: sereneTheme(),
      home: AppShell(pages: const [_Long(), Text('search-root'), Text('library-root'), Text('profile-root')]),
    ),
  ));
  await tester.pump();
}

double offset(WidgetTester t) => PrimaryScrollController.of(t.element(find.byType(_Long))).offset;

void main() {
  test('the glide is capped at about 400 ms', () {
    expect(scrollTopDuration.inMilliseconds, lessThanOrEqualTo(400));
  });

  testWidgets('tapping the active tab glides the list to the top', (tester) async {
    await pumpShell(tester);
    PrimaryScrollController.of(tester.element(find.byType(_Long))).jumpTo(900);
    await tester.pump();
    await tester.tap(find.text('Home'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(offset(tester), lessThan(900)); // on its way
    expect(offset(tester), greaterThan(0));
    await tester.pump(const Duration(milliseconds: 300));
    expect(offset(tester), 0);
  });

  testWidgets('from far down it jumps close first, then glides', (tester) async {
    await pumpShell(tester);
    final c = PrimaryScrollController.of(tester.element(find.byType(_Long)));
    c.jumpTo(15000);
    await tester.pump();
    await tester.tap(find.text('Home'));
    await tester.pump();
    expect(offset(tester), lessThan(2400)); // within about a screen already
    await tester.pump(const Duration(milliseconds: 450));
    expect(offset(tester), 0);
  });

  testWidgets('on a pushed page the tap pops to the tab root and leaves the scroll alone', (tester) async {
    await pumpShell(tester);
    final c = PrimaryScrollController.of(tester.element(find.byType(_Long)));
    c.jumpTo(600);
    await tester.pump();
    Navigator.of(tester.element(find.byType(_Long))).push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('pushed'))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('pushed'), findsOneWidget);
    await tester.tap(find.text('Home'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('pushed'), findsNothing);
    expect(offset(tester), 600);
  });

  testWidgets('a tab with no list does nothing and does not throw', (tester) async {
    await pumpShell(tester);
    await tester.tap(find.text('Search'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Search'));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
  });
}
