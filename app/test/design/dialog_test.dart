// Centred pop-ups: showSereneSheet / showSereneDialog show a card in the middle of the screen.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

/// A 360 dp phone (scale 0.9 under [SereneFit]) with one button that opens [open].
Future<void> _pump(WidgetTester t, Future<void> Function(BuildContext) open) async {
  t.view.physicalSize = const Size(720, 1480);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  addTearDown(t.view.resetViewInsets);
  await t.pumpWidget(MaterialApp(
    theme: sereneTheme(),
    builder: (c, child) => SereneFit(child: child!),
    home: Scaffold(
      body: Builder(builder: (c) => Center(child: TextButton(onPressed: () => open(c), child: const Text('open')))),
    ),
  ));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

final _card = find.byKey(const Key('sereneDialogCard'));

void main() {
  // Layout size of the whole app (400 wide) and the real-dp scale.
  const scale = 0.9;

  testWidgets('showSereneSheet shows a centred card, nothing anchored to the bottom', (t) async {
    await _pump(t, (c) => showSereneSheet<void>(c, builder: (_) => const SheetScaffold(title: 'Sleep timer', child: Text('body'))));
    expect(find.text('Sleep timer'), findsOneWidget);
    final screen = t.getRect(find.byType(Scaffold));
    final card = t.getRect(_card);
    expect((card.center.dy - screen.center.dy).abs(), lessThan(2));
    expect((card.center.dx - screen.center.dx).abs(), lessThan(2));
    expect(screen.bottom - card.bottom, greaterThan(40));
    expect(card.top - screen.top, greaterThan(40));
    expect(card.width, lessThan(screen.width));
  });

  testWidgets('tap outside closes it when dismissible', (t) async {
    await _pump(t, (c) => showSereneSheet<void>(c, builder: (_) => const SheetScaffold(title: 'Hello', child: Text('body'))));
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(find.text('Hello'), findsNothing);
  });

  testWidgets('tap outside does nothing when not dismissible, taps on the card never close it', (t) async {
    await _pump(t, (c) => showSereneDialog<void>(c, dismissible: false, builder: (_) => const SheetScaffold(title: 'Stay', child: Text('body'))));
    await t.tapAt(const Offset(5, 5));
    await t.pumpAndSettle();
    expect(find.text('Stay'), findsOneWidget);
    expect(find.byType(SereneDialogClose), findsNothing);
  });

  testWidgets('tap on the card does not close it', (t) async {
    await _pump(t, (c) => showSereneSheet<void>(c, builder: (_) => const SheetScaffold(title: 'Hello', child: Text('body'))));
    await t.tap(find.text('body'));
    await t.pumpAndSettle();
    expect(find.text('Hello'), findsOneWidget);
  });

  testWidgets('back closes it', (t) async {
    await _pump(t, (c) => showSereneSheet<void>(c, builder: (_) => const SheetScaffold(title: 'Hello', child: Text('body'))));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(find.text('Hello'), findsNothing);
  });

  testWidgets('the X closes it', (t) async {
    await _pump(t, (c) => showSereneSheet<void>(c, builder: (_) => const SheetScaffold(title: 'Hello', child: Text('body'))));
    expect(t.getSize(find.byType(SereneDialogClose)).height * scale, greaterThanOrEqualTo(47.9));
    await t.tap(find.byType(SereneDialogClose));
    await t.pumpAndSettle();
    expect(find.text('Hello'), findsNothing);
  });

  testWidgets('scrollable content scrolls inside the card, which stays within 82% of the screen', (t) async {
    await _pump(
      t,
      (c) => showSereneSheet<void>(
        c,
        builder: (_) => SheetScaffold(
          title: 'Add to playlist',
          scrollable: true,
          child: Column(children: [for (var i = 0; i < 40; i++) SizedBox(height: 60, child: Text('row $i'))]),
        ),
      ),
    );
    final screen = t.getRect(find.byType(Scaffold));
    expect(t.getRect(_card).height, lessThanOrEqualTo(screen.height * 0.82 + 0.5));
    expect(t.getRect(find.text('row 39')).top, greaterThan(t.getRect(_card).bottom));
    await t.drag(find.text('row 3'), const Offset(0, -2000));
    await t.pumpAndSettle();
    expect(t.getRect(find.text('row 39')).bottom, lessThanOrEqualTo(t.getRect(_card).bottom));
    expect(t.takeException(), isNull);
  });

  testWidgets('the keyboard inset moves the card up', (t) async {
    await _pump(t, (c) => showSereneSheet<void>(c, builder: (_) => const SheetScaffold(title: 'Sign in', child: TextField())));
    final before = t.getRect(_card);
    t.view.viewInsets = const FakeViewPadding(bottom: 600); // 300 dp
    await t.pumpAndSettle();
    final after = t.getRect(_card);
    expect(after.center.dy, lessThan(before.center.dy - 50));
    expect(after.bottom, lessThanOrEqualTo(t.getRect(find.byType(Scaffold)).bottom - 300 * 1 + 0.5));
  });

  testWidgets('dialog action buttons are at least 56 real dp tall on a 360 dp phone', (t) async {
    await _pump(
      t,
      (c) => showSereneDialog<void>(
        c,
        builder: (_) => SereneDialogScaffold(
          title: 'Delete playlist?',
          subtitle: 'This cannot be undone.',
          actions: [SereneDialogAction('Delete', () {}), SereneDialogAction('Cancel', () {}, kind: SereneDialogActionKind.secondary)],
        ),
      ),
    );
    for (final f in [find.byType(PrimaryButton), find.byType(SecondaryButton)]) {
      final h = t.getSize(find.descendant(of: f, matching: find.byType(PressableSurface))).height;
      expect(h * scale, greaterThanOrEqualTo(55.9));
    }
    expect(find.text('Delete playlist?'), findsOneWidget);
  });

  testWidgets('SheetScaffold outside a dialog keeps the old bottom-sheet look (grab handle)', (t) async {
    await t.pumpWidget(MaterialApp(theme: sereneTheme(), home: const Scaffold(body: Align(alignment: Alignment.bottomCenter, child: SheetScaffold(title: 'Old', child: Text('b'))))));
    expect(find.byType(SereneDialogClose), findsNothing);
    expect(find.text('Old'), findsOneWidget);
  });

  testWidgets('showSereneBottomSheet still slides up from the bottom', (t) async {
    await _pump(t, (c) => showSereneBottomSheet<void>(c, builder: (_) => const SheetScaffold(title: 'Low', child: Text('body'))));
    final screen = t.getRect(find.byType(Scaffold));
    expect(t.getRect(find.byType(SheetScaffold)).bottom, closeTo(screen.bottom, 1));
  });
}
