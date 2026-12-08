// Shell feel: tabs fade through and stay alive; the mini player and nav never move.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/shell/shell.dart';

class _Long extends StatelessWidget {
  const _Long();
  @override
  Widget build(BuildContext context) => Material(
        child: ListView.builder(
          itemCount: 60,
          itemBuilder: (_, i) => SizedBox(height: 60, child: Text('row $i')),
        ),
      );
}

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.7;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [shellHasTrackProvider.overrideWithValue(true)],
    child: MaterialApp(
      theme: sereneTheme(),
      home: AppShell(
        miniPlayer: const SizedBox(key: Key('mini'), height: 60, child: Text('mini-player')),
        pages: const [_Long(), Text('search-root'), Text('library-root'), Text('profile-root')],
      ),
    ),
  ));
  await tester.pump();
}

void main() {
  testWidgets('the nav and mini player stay put and tappable after scrolling down and up', (tester) async {
    await _pump(tester);
    final navBefore = tester.getTopLeft(find.byType(SereneNavBar));
    final miniBefore = tester.getTopLeft(find.byKey(const Key('mini')));
    for (final dy in [-600.0, -600.0, 300.0]) {
      await tester.drag(find.byType(ListView), Offset(0, dy));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getTopLeft(find.byType(SereneNavBar)), navBefore);
      expect(tester.getTopLeft(find.byKey(const Key('mini'))), miniBefore);
    }
    expect(find.byType(SereneNavBar).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('mini')).hitTestable(), findsOneWidget);
    await tester.tap(find.text('Search'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('search-root'), findsOneWidget);
  });

  testWidgets('the last row ends above the mini player and the nav', (tester) async {
    await _pump(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -100000));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 1));
    final last = find.text('row 59');
    expect(last.hitTestable(), findsOneWidget);
    final lastBox = tester.getRect(last);
    expect(lastBox.bottom, lessThanOrEqualTo(tester.getTopLeft(find.byKey(const Key('mini'))).dy + 0.01));
    expect(lastBox.bottom, lessThanOrEqualTo(tester.getTopLeft(find.byType(SereneNavBar)).dy + 0.01));
    expect(find.byType(SereneNavBar).hitTestable(), findsOneWidget);
    expect(find.byKey(const Key('mini')).hitTestable(), findsOneWidget);
  });

  testWidgets('switching tabs keeps each tab alive and scrolled', (tester) async {
    await _pump(tester);
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump(const Duration(milliseconds: 500));
    final before = tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
    expect(before, greaterThan(0));
    await tester.tap(find.text('Search'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Home'));
    await tester.pump(const Duration(milliseconds: 400));
    final after = tester.state<ScrollableState>(find.byType(Scrollable).first).position.pixels;
    expect(after, before);
  });
}
