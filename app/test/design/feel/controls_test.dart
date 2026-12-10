// SereneSwitch, SereneSegmented, SereneSlider: movement, haptics, sizes.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

final _calls = <String>[];

void _mockHaptics(WidgetTester t) {
  _calls.clear();
  SereneHaptics.resetForTest();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
    if (c.method == 'HapticFeedback.vibrate') _calls.add(c.arguments as String);
    return null;
  });
  addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
      theme: sereneTheme(),
      home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduced),
        child: Scaffold(body: Center(child: child)),
      ),
    );

double _knobWidth(WidgetTester t) => t.widget<Positioned>(find.descendant(of: find.byType(SereneSwitch), matching: find.byType(Positioned))).width!;
Color _trackColor(WidgetTester t) =>
    ((t.widget<DecoratedBox>(find.descendant(of: find.byType(SereneSwitch), matching: find.byType(DecoratedBox)).first)).decoration as BoxDecoration).color!;

class _SwitchHost extends StatefulWidget {
  const _SwitchHost();
  @override
  State<_SwitchHost> createState() => _SwitchHostState();
}

class _SwitchHostState extends State<_SwitchHost> {
  bool on = false;
  @override
  Widget build(BuildContext context) => Column(mainAxisSize: MainAxisSize.min, children: [
        SereneSwitch(value: on, onChanged: (v) => setState(() => on = v)),
        TextButton(onPressed: () => setState(() => on = !on), child: const Text('app flips')),
      ]);
}

void main() {
  group('SereneSwitch', () {
    testWidgets('the knob stretches mid-travel, the track fades to amber, a toggle haptic goes with the tap', (t) async {
      _mockHaptics(t);
      await t.pumpWidget(_app(const _SwitchHost()));
      final rest = _knobWidth(t);
      expect(_trackColor(t), SereneColors.ringTrack);
      await t.tap(find.byType(SereneSwitch));
      var widest = 0.0;
      for (var i = 0; i < 20; i++) {
        await t.pump(const Duration(milliseconds: 10));
        widest = math.max(widest, _knobWidth(t));
      }
      expect(widest, greaterThan(rest * 1.15), reason: 'wider while travelling');
      // The track is somewhere between the two colours part-way.
      await t.pumpAndSettle();
      expect(_knobWidth(t), closeTo(rest, 0.01), reason: 'back to a round knob');
      expect(_trackColor(t), SereneColors.amber);
      expect(_calls, ['HapticFeedbackType.lightImpact']);
    });

    testWidgets('takes 200 ms', (t) async {
      await t.pumpWidget(_app(const _SwitchHost()));
      await t.tap(find.byType(SereneSwitch));
      await t.pump();
      await t.pump(const Duration(milliseconds: 190));
      expect(t.hasRunningAnimations, isTrue);
      await t.pump(const Duration(milliseconds: 20));
      expect(t.hasRunningAnimations, isFalse);
    });

    testWidgets('a change the app makes moves the knob but never vibrates', (t) async {
      _mockHaptics(t);
      await t.pumpWidget(_app(const _SwitchHost()));
      await t.tap(find.text('app flips'));
      await t.pumpAndSettle();
      expect(_trackColor(t), SereneColors.amber);
      expect(_calls, isEmpty);
    });

    testWidgets('remove animations: no stretch, instant', (t) async {
      await t.pumpWidget(_app(const _SwitchHost(), reduced: true));
      final rest = _knobWidth(t);
      await t.tap(find.byType(SereneSwitch));
      await t.pump();
      expect(_knobWidth(t), rest);
      expect(_trackColor(t), SereneColors.amber);
    });

    testWidgets('read-only when onChanged is null, and at least 48 dp tall to tap', (t) async {
      await t.pumpWidget(_app(const SereneSwitch(value: true, onChanged: null)));
      expect(t.getSize(find.byType(SereneSwitch)).height, greaterThanOrEqualTo(48));
      await t.tap(find.byType(SereneSwitch), warnIfMissed: false);
      expect(_trackColor(t), SereneColors.amber);
    });

    testWidgets('semantics: toggled state and a tap action', (t) async {
      final h = t.ensureSemantics();
      var on = false;
      await t.pumpWidget(_app(SereneSwitch(value: on, semanticLabel: 'Fade in', onChanged: (v) => on = v)));
      expect(t.getSemantics(find.bySemanticsLabel('Fade in')), matchesSemantics(label: 'Fade in', hasToggledState: true, isToggled: false, isEnabled: true, hasEnabledState: true, hasTapAction: true));
      h.dispose();
    });
  });

  group('SereneSegmented', () {
    const segs = [SereneSegment<int>(1, 'Week'), SereneSegment<int>(2, 'Month'), SereneSegment<int>(3, 'Year')];

    Widget host(ValueChanged<int> on) => _app(SizedBox(width: 300, child: _SegHost(segs: segs, on: on)));

    double thumbLeft(WidgetTester t) => t.widget<Positioned>(find.descendant(of: find.byType(SereneSegmented<int>), matching: find.byType(Positioned)).first).left!;

    testWidgets('is at least 48 dp tall', (t) async {
      await t.pumpWidget(host((_) {}));
      expect(t.getSize(find.byType(SereneSegmented<int>)).height, greaterThanOrEqualTo(48));
    });

    testWidgets('at least 48 real dp on a 360 dp phone under SereneFit', (t) async {
      t.view.physicalSize = const Size(720, 1604);
      t.view.devicePixelRatio = 2;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(
        theme: sereneTheme(),
        builder: (c, child) => SereneFit(child: child!),
        home: Scaffold(body: Align(alignment: Alignment.topLeft, child: SizedBox(width: 300, child: SereneSegmented<int>(segments: segs, selected: 1, onChanged: (_) {})))),
      ));
      final box = t.renderObject<RenderBox>(find.byType(SereneSegmented<int>));
      final real = box.localToGlobal(Offset(0, box.size.height)).dy - box.localToGlobal(Offset.zero).dy;
      expect(real, greaterThanOrEqualTo(48 - 0.01));
    });

    testWidgets('the thumb slides over 250 ms on the move curve, and a toggle haptic goes with the tap', (t) async {
      _mockHaptics(t);
      final picked = <int>[];
      await t.pumpWidget(host(picked.add));
      final start = thumbLeft(t);
      await t.tap(find.text('Year'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 125));
      final mid = thumbLeft(t);
      await t.pumpAndSettle();
      final end = thumbLeft(t);
      expect(picked, [3]);
      expect(start, closeTo(4, 0.01)); // the thumb starts at the track's 4 dp padding
      expect(mid, allOf(greaterThan(start + 1), lessThan(end - 1)), reason: 'half way at half time');
      expect(end, greaterThan(100));
      expect(_calls, ['HapticFeedbackType.lightImpact']);
    });

    testWidgets('tapping the chosen one does nothing and does not vibrate', (t) async {
      _mockHaptics(t);
      final picked = <int>[];
      await t.pumpWidget(host(picked.add));
      await t.tap(find.text('Week'));
      await t.pumpAndSettle();
      expect(picked, isEmpty);
      expect(_calls, isEmpty);
    });

    testWidgets('semantics: buttons, one selected', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(host((_) {}));
      expect(t.getSemantics(find.bySemanticsLabel('Week')), matchesSemantics(label: 'Week', isButton: true, isSelected: true, hasSelectedState: true, hasTapAction: true, isEnabled: false, hasEnabledState: false));
      h.dispose();
    });
  });

  group('SereneSlider', () {
    Widget host({required ValueChanged<double> onChanged, ValueChanged<double>? onEnd, int? divisions, bool reduced = false}) => _app(
          SizedBox(
            width: 300,
            height: 120,
            child: Center(
              child: _SliderState(onChanged: onChanged, onEnd: onEnd, divisions: divisions),
            ),
          ),
          reduced: reduced,
        );

    final knobFinder = find.descendant(
      of: find.byType(SereneSlider),
      matching: find.byWidgetPredicate((w) => w is Positioned && w.width != null && w.width == w.height && w.width! > 10),
    );
    final pill = find.byKey(const Key('sliderValuePill'));

    testWidgets('while held the knob grows and a pill shows the value; both go on release', (t) async {
      await t.pumpWidget(host(onChanged: (_) {}));
      final rest = t.widget<Positioned>(knobFinder).width!;
      expect(pill, findsNothing);
      final box = t.getRect(find.byType(SereneSlider));
      final g = await t.startGesture(Offset(box.left + 150, box.center.dy));
      await t.pump();
      await t.pump(const Duration(milliseconds: 150));
      final held = t.widget<Positioned>(knobFinder).width!;
      expect(held, closeTo(rest * 56 / 48, 0.05));
      await g.moveBy(const Offset(40, 0));
      await t.pump(const Duration(milliseconds: 50));
      expect(pill, findsOneWidget);
      final text = t.widget<Text>(find.descendant(of: pill, matching: find.byType(Text)));
      expect(text.style!.fontFeatures!.map((f) => f.feature), contains('tnum'), reason: 'steady-width numbers');
      expect(text.data, endsWith('%'));
      await g.up();
      await t.pumpAndSettle();
      expect(pill, findsNothing);
      expect(t.widget<Positioned>(knobFinder).width, closeTo(rest, 0.01));
    });

    testWidgets('dragging reports values, lifting reports the end value', (t) async {
      final seen = <double>[];
      final ended = <double>[];
      await t.pumpWidget(host(onChanged: seen.add, onEnd: ended.add));
      final box = t.getRect(find.byType(SereneSlider));
      final g = await t.startGesture(Offset(box.left + 10, box.center.dy));
      await g.moveBy(const Offset(100, 0));
      await t.pump();
      await g.moveBy(const Offset(100, 0));
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
      expect(seen, isNotEmpty);
      expect(seen.last, greaterThan(0.5));
      expect(ended, hasLength(1));
      expect(ended.single, closeTo(seen.last, 0.0001));
    });

    testWidgets('a plain tap moves to that spot and ends', (t) async {
      final seen = <double>[];
      final ended = <double>[];
      await t.pumpWidget(host(onChanged: seen.add, onEnd: ended.add));
      final box = t.getRect(find.byType(SereneSlider));
      await t.tapAt(Offset(box.left + box.width * 0.75, box.center.dy));
      await t.pumpAndSettle();
      expect(seen.single, closeTo(0.75, 0.02));
      expect(ended.single, closeTo(0.75, 0.02));
    });

    testWidgets('with divisions every step ticks and values snap', (t) async {
      _mockHaptics(t);
      var clock = DateTime(2026, 12, 8);
      SereneHaptics.now = () => clock = clock.add(const Duration(milliseconds: 100));
      final seen = <double>[];
      await t.pumpWidget(host(onChanged: seen.add, divisions: 4));
      final box = t.getRect(find.byType(SereneSlider));
      final g = await t.startGesture(Offset(box.left + 2, box.center.dy));
      for (var i = 0; i < 6; i++) {
        await g.moveBy(Offset(box.width / 5, 0));
        await t.pump();
      }
      await g.up();
      await t.pumpAndSettle();
      expect(seen, isNotEmpty);
      for (final v in seen) {
        expect((v * 4 - (v * 4).round()).abs(), lessThan(1e-9), reason: '$v is on a quarter');
      }
      final ticks = _calls.where((c) => c == 'HapticFeedbackType.selectionClick').length;
      expect(ticks, greaterThanOrEqualTo(3));
      expect(ticks, lessThanOrEqualTo(4));
    });

    testWidgets('no ticks without divisions', (t) async {
      _mockHaptics(t);
      await t.pumpWidget(host(onChanged: (_) {}));
      final box = t.getRect(find.byType(SereneSlider));
      final g = await t.startGesture(Offset(box.left + 2, box.center.dy));
      await g.moveBy(Offset(box.width * 0.8, 0));
      await t.pump();
      await g.up();
      await t.pumpAndSettle();
      expect(_calls, isEmpty);
    });

    testWidgets('the touch target is at least 48 dp tall', (t) async {
      await t.pumpWidget(host(onChanged: (_) {}));
      expect(t.getSize(find.byType(SereneSlider)).height, greaterThanOrEqualTo(48));
    });

    testWidgets('semantics: a slider with a value and increase / decrease', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(host(onChanged: (_) {}));
      final node = t.getSemantics(find.byType(SereneSlider));
      expect(node.value, '50%');
      expect(node.getSemanticsData().hasAction(SemanticsAction.increase), isTrue);
      expect(node.getSemanticsData().hasAction(SemanticsAction.decrease), isTrue);
      h.dispose();
    });
  });
}

/// Holds the slider's value (starts at 0.5 for the semantics test, 0 for drags: it
/// follows what onChanged reports).
class _SliderState extends StatefulWidget {
  const _SliderState({required this.onChanged, this.onEnd, this.divisions});
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onEnd;
  final int? divisions;
  @override
  State<_SliderState> createState() => _SliderStateState();
}

class _SliderStateState extends State<_SliderState> {
  double v = 0.5;
  @override
  Widget build(BuildContext context) => SereneSlider(
        value: v,
        divisions: widget.divisions,
        onChanged: (x) {
          setState(() => v = x);
          widget.onChanged(x);
        },
        onChangeEnd: widget.onEnd,
      );
}

class _SegHost extends StatefulWidget {
  const _SegHost({required this.segs, required this.on});
  final List<SereneSegment<int>> segs;
  final ValueChanged<int> on;
  @override
  State<_SegHost> createState() => _SegHostState();
}

class _SegHostState extends State<_SegHost> {
  int sel = 1;
  @override
  Widget build(BuildContext context) => SereneSegmented<int>(
        segments: widget.segs,
        selected: sel,
        onChanged: (v) {
          setState(() => sel = v);
          widget.on(v);
        },
      );
}
