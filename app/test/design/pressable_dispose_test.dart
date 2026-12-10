import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/widgets/pressable.dart';

// A pointer up/cancel that arrives after the pressable's state is disposed used to
// throw "Null check operator used on a null value" from SereneMotion.reduced(context).

Widget _app({required bool reduced, required Widget Function(BuildContext) pressable}) {
  return MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
      child: child!,
    ),
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            key: const Key('open'),
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (context) => Scaffold(body: Center(child: pressable(context))),
            )),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  );
}

Future<void> _openRoute(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('open')));
  await tester.pumpAndSettle();
}

void main() {
  for (final reduced in [false, true]) {
    final tag = reduced ? 'reduced motion' : 'normal motion';

    testWidgets('tap that pops its own route does not throw ($tag)', (tester) async {
      await tester.pumpWidget(_app(
        reduced: reduced,
        pressable: (context) => SerenePressable(
          key: const Key('p'),
          width: 120,
          height: 60,
          onTap: () => Navigator.of(context).pop(),
          child: const Text('go'),
        ),
      ));
      await _openRoute(tester);
      await tester.tap(find.byKey(const Key('p')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('p')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('route popped while held, then pointer up does not throw ($tag)', (tester) async {
      late BuildContext inner;
      await tester.pumpWidget(_app(
        reduced: reduced,
        pressable: (context) {
          inner = context;
          return SerenePressable(key: const Key('p'), width: 120, height: 60, onTap: () {}, child: const Text('go'));
        },
      ));
      await _openRoute(tester);
      final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('p'))));
      await tester.pump();
      Navigator.of(inner).pop();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('p')), findsNothing);
      await gesture.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('route popped while held, then pointer cancel does not throw ($tag)', (tester) async {
      late BuildContext inner;
      await tester.pumpWidget(_app(
        reduced: reduced,
        pressable: (context) {
          inner = context;
          return SerenePressable(key: const Key('p'), width: 120, height: 60, onTap: () {}, child: const Text('go'));
        },
      ));
      await _openRoute(tester);
      final gesture = await tester.startGesture(tester.getCenter(find.byKey(const Key('p'))));
      await tester.pump();
      Navigator.of(inner).pop();
      await tester.pumpAndSettle();
      await gesture.cancel();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('route popped while held, then a stale move does not throw ($tag)', (tester) async {
      late BuildContext inner;
      await tester.pumpWidget(_app(
        reduced: reduced,
        pressable: (context) {
          inner = context;
          return SerenePressable(key: const Key('p'), width: 120, height: 60, onTap: () {}, child: const Text('go'));
        },
      ));
      await _openRoute(tester);
      final start = tester.getCenter(find.byKey(const Key('p')));
      final gesture = await tester.startGesture(start);
      await tester.pump();
      Navigator.of(inner).pop();
      await tester.pumpAndSettle();
      await gesture.moveTo(start + Offset(kTouchSlop * 4, 0));
      await gesture.up();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  }
}
