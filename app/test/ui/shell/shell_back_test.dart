// Back: leaves the app from Home's first page; elsewhere the shell handles it.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/shell/shell.dart';

Future<void> _pump(WidgetTester tester) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.7;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [shellHasTrackProvider.overrideWithValue(false)],
    child: MaterialApp(
      theme: sereneTheme(),
      home: const AppShell(pages: [Text('home-root'), Text('search-root'), Text('library-root'), Text('profile-root')]),
    ),
  ));
  await tester.pump();
}

bool _canPop(WidgetTester t) =>
    (find.ancestor(of: find.byType(ShellFrame), matching: find.byWidgetPredicate((w) => w is PopScope)).evaluate().first.widget as PopScope).canPop;

void main() {
  testWidgets('on Home\'s first page Back is left to the system (the app can close)', (tester) async {
    await _pump(tester);
    expect(_canPop(tester), isTrue);
  });

  testWidgets('Back on another tab goes to Home first', (tester) async {
    await _pump(tester);
    await tester.tap(find.text('Library'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('library-root'), findsOneWidget);
    expect(_canPop(tester), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('home-root'), findsOneWidget);
    expect(find.text('library-root'), findsNothing);
    expect(_canPop(tester), isTrue);
  });

  testWidgets('Back inside a pushed page pops that page, then Home may close', (tester) async {
    await _pump(tester);
    Navigator.of(tester.element(find.text('home-root'))).push(MaterialPageRoute<void>(builder: (_) => const Text('album-page')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('album-page'), findsOneWidget);
    expect(_canPop(tester), isFalse);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('album-page'), findsNothing);
    expect(find.text('home-root'), findsOneWidget);
    expect(_canPop(tester), isTrue);
  });

  testWidgets('tabs are built on their first visit, then kept', (tester) async {
    await _pump(tester);
    expect(find.text('library-root', skipOffstage: false), findsNothing);
    expect(find.text('search-root', skipOffstage: false), findsNothing);
    await tester.tap(find.text('Library'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('library-root'), findsOneWidget);
    await tester.tap(find.text('Home'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('library-root', skipOffstage: false), findsOneWidget); // kept alive
    expect(find.text('search-root', skipOffstage: false), findsNothing); // never visited
  });
}
