// SereneHintTarget.enabled: off means never registered, never shown, never seen; turning on
// registers it; turning off while its hint is up closes it without marking it seen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Widget _app(bool enabled) => MaterialApp(
      theme: sereneTheme(),
      builder: (c, w) => SereneFit(child: w!),
      home: Scaffold(
        backgroundColor: SereneColors.ground,
        body: Center(
          child: SereneHintTarget(
            id: 'sync',
            text: 'Sign in tip.',
            enabled: enabled,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: const SizedBox(width: 56, height: 56, child: ColoredBox(color: SereneColors.surface2)),
            ),
          ),
        ),
      ),
    );

Future<void> _settle(WidgetTester t) async {
  await t.pump();
  await t.pump(SereneHints.settle + const Duration(milliseconds: 100));
  await t.pump(const Duration(milliseconds: 30));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  late MemoryHintStore store;
  setUp(() {
    SereneHints.debugReset();
    store = MemoryHintStore();
    SereneHints.store = store;
    SereneBoot.finished.value = true;
  });
  tearDown(() {
    SereneHints.debugReset();
    SereneBoot.finished.value = true;
  });

  testWidgets('enabled: false shows nothing and marks nothing seen', (t) async {
    await t.pumpWidget(_app(false));
    await _settle(t);
    expect(find.text('Sign in tip.'), findsNothing);
    expect(SereneHints.isShowing, isFalse);
    expect(await store.seen(), isNot(contains('sync')));
  });

  testWidgets('flipped to true: the hint shows', (t) async {
    await t.pumpWidget(_app(false));
    await _settle(t);
    expect(find.text('Sign in tip.'), findsNothing);

    await t.pumpWidget(_app(true));
    await _settle(t);
    expect(find.text('Sign in tip.'), findsOneWidget);
    expect(await store.seen(), contains('sync'));
    await t.tap(find.text('Got it'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
  });

  testWidgets('flipped to false while showing: it closes and the id is not seen', (t) async {
    await t.pumpWidget(_app(true));
    await _settle(t);
    expect(find.text('Sign in tip.'), findsOneWidget);

    await t.pumpWidget(_app(false));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Sign in tip.'), findsNothing);
    expect(SereneHints.isShowing, isFalse);
    expect(await store.seen(), isNot(contains('sync')));

    // And it can come back as normal.
    await t.pumpWidget(_app(true));
    await _settle(t);
    expect(find.text('Sign in tip.'), findsOneWidget);
    await t.tap(find.text('Got it'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
  });
}
