import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import 'support.dart';

Widget _host({bool initial = false, bool reduced = false, required List<bool> changes}) => pieceApp(
      StatefulBuilder(builder: (context, setState) {
        return _Heart(initial: initial, changes: changes);
      }),
      reduced: reduced,
    );

class _Heart extends StatefulWidget {
  const _Heart({required this.initial, required this.changes});
  final bool initial;
  final List<bool> changes;
  @override
  State<_Heart> createState() => _HeartState();
}

class _HeartState extends State<_Heart> {
  late bool liked = widget.initial;
  @override
  Widget build(BuildContext context) => SereneHeartButton(
        liked: liked,
        onChanged: (v) {
          widget.changes.add(v);
          setState(() => liked = v);
        },
      );
}

double _filled(WidgetTester t) => t.widget<Opacity>(find.byKey(const Key('sereneHeartFilled'))).opacity;
final _burst = find.byKey(const Key('sereneHeartBurst'));
const _lightImpact = 'HapticFeedbackType.lightImpact';

void main() {
  testWidgets('builds unliked and liked', (t) async {
    usePhone(t);
    await t.pumpWidget(_host(changes: []));
    expect(_filled(t), 0);
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_host(initial: true, changes: []));
    await t.pump();
    expect(_filled(t), 1);
    expect(_burst, findsNothing, reason: 'a heart that starts liked does not burst');
  });

  testWidgets('touch target is at least 48 real dp', (t) async {
    usePhone(t);
    await t.pumpWidget(_host(changes: []));
    final s = t.getSize(find.byType(SerenePressable));
    expect(s.width, greaterThanOrEqualTo(minTapLayout - 0.01));
    expect(s.height, greaterThanOrEqualTo(minTapLayout - 0.01));
  });

  testWidgets('like: haptic on the tap frame, fill 200 ms on the enter curve, burst gone by 450 ms', (t) async {
    usePhone(t);
    final haptics = recordHaptics(t);
    final changes = <bool>[];
    await t.pumpWidget(_host(changes: changes));
    await t.tap(find.byType(SereneHeartButton));
    // The vibration is out before any frame of the fill has run.
    expect(haptics, contains(_lightImpact));
    expect(haptics.length, 1, reason: 'confirm = one vibration');
    expect(changes, [true]);
    await t.pump();
    expect(_filled(t), 0, reason: 'frame 0 of the fill');
    await t.pump(const Duration(milliseconds: 100));
    expect(_filled(t), closeTo(SereneMotion.enter.transform(0.5), 0.001));
    expect(_burst, findsOneWidget);
    await t.pump(const Duration(milliseconds: 100));
    expect(_filled(t), closeTo(1, 0.001), reason: 'filled at 200 ms');
    expect(_burst, findsOneWidget);
    await t.pump(const Duration(milliseconds: 240));
    expect(_burst, findsOneWidget, reason: 'still bursting at 440 ms');
    await t.pump(const Duration(milliseconds: 20));
    expect(_burst, findsNothing, reason: 'whole thing is over before 500 ms');
    expect(SereneHeartButton.burstDuration.inMilliseconds, lessThan(500));
  });

  testWidgets('burst is one painter with 6 dots', (t) async {
    usePhone(t);
    await t.pumpWidget(_host(changes: []));
    await t.tap(find.byType(SereneHeartButton));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(_burst, findsOneWidget);
    expect(SereneHeartButton.dots, 6);
    // Only one custom painter belongs to the burst.
    expect(find.descendant(of: find.byType(SereneHeartButton), matching: _burst), findsOneWidget);
  });

  testWidgets('unlike: 150 ms linear fade, no burst, no bounce, no haptic', (t) async {
    usePhone(t);
    final haptics = recordHaptics(t);
    final changes = <bool>[];
    await t.pumpWidget(_host(initial: true, changes: changes));
    await t.pump();
    await t.tap(find.byType(SereneHeartButton));
    await t.pump();
    expect(changes, [false]);
    expect(haptics, isEmpty);
    await t.pump(const Duration(milliseconds: 75));
    expect(_filled(t), closeTo(0.5, 0.01));
    expect(_burst, findsNothing);
    final scale = t.widget<Transform>(find.descendant(of: find.byKey(const Key('sereneHeartFilled')), matching: find.byType(Transform)).first);
    expect(scale.transform.storage[0], 1, reason: 'no scale on unlike');
    await t.pump(const Duration(milliseconds: 75));
    expect(_filled(t), 0);
    expect(haptics, isEmpty);
  });

  testWidgets('the parent changing liked animates without a vibration', (t) async {
    usePhone(t);
    final haptics = recordHaptics(t);
    final liked = ValueNotifier(false);
    await t.pumpWidget(pieceApp(ValueListenableBuilder<bool>(valueListenable: liked, builder: (_, v, _) => SereneHeartButton(liked: v, onChanged: (_) {}))));
    liked.value = true;
    await t.pump();
    await t.pump(const Duration(milliseconds: 200));
    expect(_filled(t), closeTo(1, 0.001));
    expect(haptics, isEmpty);
  });

  testWidgets('remove animations: swaps at once, no burst', (t) async {
    usePhone(t);
    recordHaptics(t);
    await t.pumpWidget(_host(reduced: true, changes: []));
    await t.tap(find.byType(SereneHeartButton));
    await t.pump();
    expect(_filled(t), 1);
    expect(_burst, findsNothing);
    await t.tap(find.byType(SereneHeartButton));
    await t.pump();
    expect(_filled(t), 0);
  });

  testWidgets('no onChanged: not tappable', (t) async {
    usePhone(t);
    final haptics = recordHaptics(t);
    await t.pumpWidget(pieceApp(const SereneHeartButton(liked: false, onChanged: null)));
    await t.tap(find.byType(SereneHeartButton));
    await t.pump();
    expect(haptics, isEmpty);
    expect(_filled(t), 0);
  });
}
