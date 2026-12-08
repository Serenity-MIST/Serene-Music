// Messages from every tab (and a pushed page) are drawn, just above the mini player.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/shell/shell.dart';

class _Root extends StatelessWidget {
  const _Root(this.name);
  final String name;
  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextButton(onPressed: () => showSereneMessage(context, 'hello from $name'), child: Text('say $name')),
          TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => Material(child: Builder(builder: (c) => TextButton(onPressed: () => showSereneMessage(c, 'Hello from album'), child: const Text('say album')))),
            )),
            child: Text('open $name'),
          ),
        ]),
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
        pages: const [_Root('home'), _Root('search'), _Root('library'), _Root('profile')],
      ),
    ),
  ));
  await tester.pump();
}

Future<void> _expectShown(WidgetTester tester, String text) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  expect(find.text(text), findsOneWidget);
  final pill = tester.getRect(find.byType(SnackBar));
  final mini = tester.getRect(find.byKey(const Key('mini')));
  expect(pill.bottom, lessThanOrEqualTo(mini.top), reason: 'the pill sits above the mini player');
  expect(mini.top - pill.bottom, lessThan(40), reason: 'and not lifted twice');
  expect(find.byType(SereneNavBar).hitTestable(), findsOneWidget);
}

void main() {
  testWidgets('a message from Home is drawn above the mini player', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('say home'));
    await _expectShown(tester, 'Hello from home');
  });

  testWidgets('messages from Search and Library are drawn too', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Search'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('say search'));
    await _expectShown(tester, 'Hello from search');
    await tester.pump(const Duration(seconds: 5));
    await tester.tap(find.text('Library'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('say library'));
    await _expectShown(tester, 'Hello from library');
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('a message from a pushed page is drawn', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('open home'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.text('say album'));
    await _expectShown(tester, 'Hello from album');
    await tester.pump(const Duration(seconds: 5));
  });
}
