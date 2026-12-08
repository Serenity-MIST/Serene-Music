// SerenePressable: instant pressed look, 150 ms fade back, 0.97 scale, action on lift,
// scroll-safe, reduced-motion safe.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Color _fill(WidgetTester t) {
  final c = t.widget<Container>(find.descendant(of: find.byType(SerenePressable), matching: find.byType(Container)).first);
  return (c.decoration! as ShapeDecoration).color!;
}

double _scale(WidgetTester t) {
  final fs = find.descendant(of: find.byType(SerenePressable), matching: find.byType(Transform));
  if (fs.evaluate().isEmpty) return 1;
  return t.widget<Transform>(fs.first).transform.storage[0];
}

Future<void> _pump(WidgetTester t, Widget child, {bool reduced = false}) => t.pumpWidget(MaterialApp(
      theme: sereneTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(body: child),
      ),
    ));

void main() {
  setUp(SereneHaptics.resetForTest);

  testWidgets('the fill is surface-2 on the very next frame after touch-down', (t) async {
    await _pump(t, Center(child: SerenePressable(onTap: () {}, width: 200, height: 56, child: const Text('Row'))));
    expect(_fill(t), SereneColors.transparent);
    final g = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump(); // one frame, no 100 ms wait
    expect(_fill(t), SereneColors.surface2);
    await g.up();
  });

  testWidgets('the fill fades back over 150 ms after release', (t) async {
    await _pump(t, Center(child: SerenePressable(onTap: () {}, width: 200, height: 56, child: const Text('Row'))));
    final g = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump();
    await g.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 75));
    final mid = _fill(t);
    expect(mid, isNot(SereneColors.surface2));
    expect(mid, isNot(SereneColors.transparent));
    await t.pump(const Duration(milliseconds: 100));
    expect(_fill(t), SereneColors.transparent);
  });

  testWidgets('sinks to 0.97 while held and returns over 150 ms', (t) async {
    await _pump(t, Center(child: SerenePressable(onTap: () {}, width: 200, height: 56, child: const Text('Row'))));
    final g = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(_scale(t), closeTo(0.97, 0.001));
    await g.up();
    await t.pump();
    await t.pump(const Duration(milliseconds: 75));
    expect(_scale(t), allOf(greaterThan(0.97), lessThan(1.0)));
    await t.pump(const Duration(milliseconds: 100));
    expect(_scale(t), 1);
  });

  testWidgets('the action fires on lift, with the haptic just before it', (t) async {
    final log = <String>[];
    await _pump(
        t,
        Center(
          child: SerenePressable(
            onTap: () => log.add('tap'),
            haptic: () => log.add('haptic'),
            width: 200,
            height: 56,
            child: const Text('Row'),
          ),
        ));
    final g = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump(const Duration(milliseconds: 300));
    expect(log, isEmpty, reason: 'nothing happens on touch-down');
    await g.up();
    await t.pump();
    expect(log, ['haptic', 'tap']);
  });

  testWidgets('long press fires onLongPress, not onTap', (t) async {
    var tapped = 0, held = 0;
    await _pump(t, Center(child: SerenePressable(onTap: () => tapped++, onLongPress: () => held++, width: 200, height: 56, child: const Text('Row'))));
    await t.longPress(find.text('Row'));
    expect(held, 1);
    expect(tapped, 0);
  });

  testWidgets('a drag lets go of the look and never fires the tap (scrolling still works)', (t) async {
    var tapped = 0;
    final controller = ScrollController();
    await _pump(
        t,
        ListView(controller: controller, children: [
          SerenePressable(onTap: () => tapped++, height: 80, child: const Text('Row')),
          const SizedBox(height: 2000),
        ]));
    final g = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump();
    expect(_fill(t), SereneColors.surface2);
    await g.moveBy(const Offset(0, -60));
    await t.pump();
    await g.moveBy(const Offset(0, -60));
    await t.pump();
    // The look is let go as soon as the finger passes the touch slop.
    await t.pump(const Duration(milliseconds: 200));
    expect(_fill(t), SereneColors.transparent);
    await g.up();
    await t.pumpAndSettle();
    expect(tapped, 0);
    expect(controller.offset, greaterThan(0), reason: 'the list scrolled');
  });

  testWidgets('remove animations: instant fill both ways, no scale', (t) async {
    await _pump(t, Center(child: SerenePressable(onTap: () {}, width: 200, height: 56, child: const Text('Row'))), reduced: true);
    final g = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump();
    expect(_fill(t), SereneColors.surface2);
    await t.pump(const Duration(milliseconds: 200));
    expect(_scale(t), 1);
    await g.up();
    await t.pump();
    expect(_fill(t), SereneColors.transparent);
  });

  testWidgets('without onTap it is plain: no fill, no scale', (t) async {
    await _pump(t, const Center(child: SerenePressable(width: 200, height: 56, child: Text('Row'))));
    final g = await t.startGesture(t.getCenter(find.text('Row')));
    await t.pump(const Duration(milliseconds: 200));
    expect(_fill(t), SereneColors.transparent);
    expect(_scale(t), 1);
    await g.up();
  });

  testWidgets('shape and colours: a pill with its own colour', (t) async {
    await _pump(
        t,
        Center(
          child: SerenePressable(onTap: () {}, color: SereneColors.surface, shape: const CircleBorder(), width: 56, height: 56, child: const Text('x')),
        ));
    final c = t.widget<Container>(find.descendant(of: find.byType(SerenePressable), matching: find.byType(Container)).first);
    final d = c.decoration! as ShapeDecoration;
    expect(d.shape, isA<CircleBorder>());
    expect(d.color, SereneColors.surface);
  });

  testWidgets('semantics: a button with a label, activatable', (t) async {
    final h = t.ensureSemantics();
    var tapped = 0;
    await _pump(t, Center(child: SerenePressable(onTap: () => tapped++, semanticLabel: 'Open album', width: 200, height: 56, child: const Text('Row'))));
    expect(find.bySemanticsLabel('Open album'), findsOneWidget);
    expect(t.getSemantics(find.bySemanticsLabel('Open album')), matchesSemantics(label: 'Open album', isButton: true, isEnabled: true, hasEnabledState: true, hasTapAction: true));
    await t.tap(find.bySemanticsLabel('Open album'));
    expect(tapped, 1);
    h.dispose();
  });

  testWidgets('haptic through SereneHaptics fires once on tap and not when off', (t) async {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'HapticFeedback.vibrate') calls.add(c.arguments as String);
      return null;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await _pump(t, Center(child: SerenePressable(onTap: () {}, haptic: SereneHaptics.toggle, width: 200, height: 56, child: const Text('Row'))));
    await t.tap(find.text('Row'));
    await t.pump();
    expect(calls, ['HapticFeedbackType.lightImpact']);
    calls.clear();
    SereneHaptics.enabled = false;
    await t.tap(find.text('Row'));
    await t.pump();
    expect(calls, isEmpty);
  });
}
