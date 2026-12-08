// showSereneMessage: 4 s, 7 s with an action, one at a time, action works.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Future<BuildContext> _pump(WidgetTester t) async {
  late BuildContext ctx;
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox.expand();
    })),
  ));
  return ctx;
}

void main() {
  testWidgets('a plain message stays 4 s', (t) async {
    final c = await _pump(t);
    showSereneMessage(c, 'Saved');
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('Saved'), findsOneWidget);
    expect(t.widget<SnackBar>(find.byType(SnackBar)).duration, const Duration(seconds: 4));
    await t.pump(const Duration(milliseconds: 3600)); // 3.85 s
    expect(find.text('Saved'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    expect(find.text('Saved'), findsNothing);
  });

  testWidgets('a message with an action stays 7 s and the action runs and closes it', (t) async {
    var undone = 0;
    final c = await _pump(t);
    showSereneMessage(c, 'Added to Evening Calm', action: 'View', onAction: () => undone++);
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('View'), findsOneWidget);
    expect(t.widget<SnackBar>(find.byType(SnackBar)).duration, const Duration(seconds: 7));
    await t.pump(const Duration(seconds: 5)); // well past 4 s
    expect(find.text('Added to Evening Calm'), findsOneWidget);
    await t.tap(find.text('View'));
    await t.pumpAndSettle();
    expect(undone, 1);
    expect(find.text('Added to Evening Calm'), findsNothing);
  });

  testWidgets('an action message goes by itself after 7 s (it does not wait to be swiped)', (t) async {
    final c = await _pump(t);
    showSereneMessage(c, 'Removed', action: 'Undo', onAction: () {});
    await t.pump();
    await t.pump(const Duration(milliseconds: 300)); // it has come in; the 7 s starts now
    await t.pump(const Duration(seconds: 7, milliseconds: 100));
    await t.pumpAndSettle();
    expect(find.text('Removed'), findsNothing);
  });

  testWidgets('one at a time: a new message replaces the old one', (t) async {
    final c = await _pump(t);
    showSereneMessage(c, 'First');
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    showSereneMessage(c, 'Second');
    await t.pump();
    await t.pump(const Duration(milliseconds: 600));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('it comes in over 200 ms', (t) async {
    final c = await _pump(t);
    showSereneMessage(c, 'Saved');
    await t.pump();
    await t.pump(const Duration(milliseconds: 190));
    // Still moving at 190 ms, settled by 210 ms (the 4 s hold is a timer, not an animation).
    expect(t.hasRunningAnimations, isTrue);
    await t.pump(const Duration(milliseconds: 30));
    expect(t.hasRunningAnimations, isFalse);
  });

  testWidgets('the explicit duration still wins; raw errors are still cleaned', (t) async {
    final c = await _pump(t);
    showSereneMessage(c, 'AnyhowException(sync is not set up)', duration: const Duration(seconds: 2));
    await t.pump();
    await t.pump(const Duration(milliseconds: 250));
    expect(find.text('Sync is not set up'), findsOneWidget);
    expect(t.widget<SnackBar>(find.byType(SnackBar)).duration, const Duration(seconds: 2));
    await t.pumpAndSettle(const Duration(milliseconds: 100));
  });
}
