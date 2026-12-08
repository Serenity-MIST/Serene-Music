// The first SereneBoot of a run plays the whole bloom (cold). A second one in the same
// run, or the app coming back after its activity was destroyed (detached then resumed),
// plays the short one: the flower only, no words. A plain pause and resume plays nothing.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

class _Counter extends StatefulWidget {
  const _Counter();
  static int inits = 0;
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  void initState() {
    super.initState();
    _Counter.inits++;
  }

  @override
  Widget build(BuildContext context) => const Text('app');
}

void main() {
  setUp(() {
    SereneLaunchGate.skipFirstFrameWait = true;
    SereneLaunchGate.played = false;
    SereneBoot.resetWarmStart();
    _Counter.inits = 0;
  });
  tearDown(() {
    SereneLaunchGate.skipFirstFrameWait = false;
    SereneLaunchGate.played = false;
    SereneBoot.resetWarmStart();
  });

  final overlay = find.byKey(SereneBoot.overlayKey);

  Future<void> frames(WidgetTester t, int n) async {
    for (var i = 0; i < n; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
  }

  // The framework only allows real transitions, so walk them the way Android does.
  void away(WidgetTester t) {
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.detached]) {
      t.binding.handleAppLifecycleStateChanged(s);
    }
  }

  void back(WidgetTester t) {
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed); // detached -> resumed
  }

  Future<void> unmount(WidgetTester t) async => t.pumpWidget(const SizedBox.shrink());

  testWidgets('first boot blooms: overlay and logo show while boot is pending', (t) async {
    final gate = Completer<Widget>();
    await t.pumpWidget(SereneBoot(boot: () => gate.future));
    await t.pump(const Duration(milliseconds: 16));
    expect(overlay, findsOneWidget);
    expect(find.byType(SereneLaunch), findsOneWidget);
    expect(t.widget<SereneLaunch>(find.byType(SereneLaunch)).words, isTrue);
    gate.complete(const Text('app'));
    await frames(t, 100);
    expect(find.text('app'), findsOneWidget);
    expect(overlay, findsNothing);
    await unmount(t);
  });

  testWidgets('second boot in the same run: the short bloom, flower only, then the app', (t) async {
    await t.pumpWidget(SereneBoot(boot: () async => const Text('first')));
    await frames(t, 100);
    await unmount(t);

    final gate = Completer<Widget>();
    var calls = 0;
    await t.pumpWidget(SereneBoot(boot: () {
      calls++;
      return gate.future;
    }));
    expect(calls, 1);
    expect(overlay, findsOneWidget);
    expect(t.widget<SereneLaunch>(find.byType(SereneLaunch)).words, isFalse);
    gate.complete(const Text('app'));
    // Reaches the short end and holds there; no words at any time.
    await frames(t, 30); // 0.48 s, inside the short bloom
    final l = t.widget<SereneLaunch>(find.byType(SereneLaunch));
    expect(find.text('Music'), findsNothing);
    expect(find.text('S'), findsNothing);
    expect(l.time, lessThanOrEqualTo(SereneBoot.warmEnd + 1e-9));
    await frames(t, 100);
    expect(find.text('app'), findsOneWidget);
    expect(overlay, findsNothing);
    await unmount(t);
  });

  testWidgets('warm start: boot throwing still shows the error', (t) async {
    await t.pumpWidget(SereneBoot(boot: () async => const Text('first')));
    await frames(t, 100);
    await unmount(t);

    await t.pumpWidget(SereneBoot(boot: () async => throw StateError('boom')));
    await frames(t, 100);
    expect(find.text('Serene could not start.'), findsOneWidget);
    expect(overlay, findsNothing);
    await unmount(t);

    // A custom error builder is used on a warm start too.
    await t.pumpWidget(SereneBoot(
      boot: () async => throw StateError('boom'),
      errorBuilder: (e, s) => Text('custom $e'),
    ));
    await frames(t, 100);
    expect(find.textContaining('custom'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('activity destroyed then back (detached, resumed): the short bloom over the built app', (t) async {
    await t.pumpWidget(SereneBoot(boot: () async => const _Counter()));
    await frames(t, 100);
    expect(overlay, findsNothing);
    expect(_Counter.inits, 1);

    away(t);
    await t.pump();
    expect(overlay, findsNothing); // nothing while it is away
    back(t);
    await t.pump();
    expect(overlay, findsOneWidget);
    final first = t.widget<SereneLaunch>(find.byType(SereneLaunch));
    expect(first.words, isFalse);
    expect(first.time, 0);

    var exitedAt = -1.0;
    var frameCount = 0;
    while (overlay.evaluate().isNotEmpty && frameCount < 200) {
      await t.pump(const Duration(milliseconds: 16));
      frameCount++;
      expect(find.text('app'), findsOneWidget); // the app stays mounted underneath
      expect(find.text('Music'), findsNothing);
      if (overlay.evaluate().isEmpty) break;
      final l = t.widget<SereneLaunch>(find.byType(SereneLaunch));
      if (exitedAt < 0 && l.fade!.value < 1) exitedAt = l.time;
    }
    expect(exitedAt, closeTo(SereneBoot.warmEnd, 1e-9));
    expect(overlay, findsNothing);
    expect(_Counter.inits, 1); // never rebuilt from scratch
    // A second round trip blooms again.
    away(t);
    back(t);
    await t.pump();
    expect(overlay, findsOneWidget);
    await frames(t, 100);
    expect(overlay, findsNothing);
    await unmount(t);
  });

  testWidgets('plain pause and resume (app switch, screen off) shows nothing', (t) async {
    await t.pumpWidget(SereneBoot(boot: () async => const _Counter()));
    await frames(t, 100);
    for (final s in [AppLifecycleState.inactive, AppLifecycleState.hidden, AppLifecycleState.paused, AppLifecycleState.hidden, AppLifecycleState.inactive]) {
      t.binding.handleAppLifecycleStateChanged(s);
      await t.pump();
    }
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    await frames(t, 5);
    expect(overlay, findsNothing);
    expect(find.byType(SereneLaunch), findsNothing);
    expect(find.text('app'), findsOneWidget);
    await unmount(t);
  });

  testWidgets('detached while the first bloom is still playing does not restart it', (t) async {
    final gate = Completer<Widget>();
    await t.pumpWidget(SereneBoot(boot: () => gate.future));
    await frames(t, 10);
    final before = t.widget<SereneLaunch>(find.byType(SereneLaunch)).time;
    away(t);
    back(t);
    await t.pump(const Duration(milliseconds: 16));
    expect(t.widget<SereneLaunch>(find.byType(SereneLaunch)).time, greaterThan(before));
    gate.complete(const Text('app'));
    await frames(t, 200);
    await unmount(t);
  });
}
