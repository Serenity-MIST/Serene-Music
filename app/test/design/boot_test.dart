// SereneBoot: the bloom shows at once, plays to its end (cold: the whole bloom with
// the words; warm: the flower only), holds while the app boots, then hands over.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Widget _app() => MaterialApp(
      builder: (c, child) => SereneFit(child: SereneLaunchGate(enabled: true, child: child!)),
      home: const Text('app'),
    );

Future<void> _frames(WidgetTester t, int n) async {
  for (var i = 0; i < n; i++) {
    await t.pump(const Duration(milliseconds: 16));
  }
}

/// What a whole run looked like, frame by frame (16 ms each).
class _Run {
  int frames = 0;
  int? mountedAt; // frame the app first appeared
  int? exitAt; // frame the overlay's fade first dropped below 1
  int? removedAt; // frame the overlay went
  double? timeAtMount;
  double? timeAtExit;
  double endTime = 0; // last SereneLaunch time seen
  bool sawText = false; // any of S, e, r, n, Music in the tree
  bool sawLetter = false;
  bool sawMusic = false;
}

Future<_Run> _watch(WidgetTester t, {int max = 400, Finder? app}) async {
  final overlay = find.byKey(SereneBoot.overlayKey);
  final appFinder = app ?? find.text('app');
  final r = _Run();
  while (r.frames < max) {
    await t.pump(const Duration(milliseconds: 16));
    r.frames++;
    if (overlay.evaluate().isEmpty) {
      r.removedAt ??= r.frames;
      break;
    }
    final l = t.widget<SereneLaunch>(find.byType(SereneLaunch));
    r.endTime = l.time;
    if (appFinder.evaluate().isNotEmpty) {
      r.mountedAt ??= r.frames;
      r.timeAtMount ??= l.time;
    }
    if (l.fade!.value < 1) {
      r.exitAt ??= r.frames;
      r.timeAtExit ??= l.time;
    }
    if (find.text('Music').evaluate().isNotEmpty) r.sawMusic = true;
    if (find.text('S').evaluate().isNotEmpty) r.sawLetter = true;
  }
  r.sawText = r.sawMusic || r.sawLetter;
  return r;
}

void main() {
  setUp(() {
    SereneLaunchGate.skipFirstFrameWait = true;
    SereneLaunchGate.played = false;
    SereneBoot.resetWarmStart();
  });
  tearDown(() {
    SereneLaunchGate.skipFirstFrameWait = false;
    SereneLaunchGate.played = false;
    SereneBoot.resetWarmStart();
  });

  Future<void> unmount(WidgetTester t) async => t.pumpWidget(const SizedBox.shrink());

  testWidgets('first frame paints the disc before boot completes', (t) async {
    final c = Completer<Widget>();
    await t.pumpWidget(SereneBoot(boot: () => c.future));
    final l = t.widget<SereneLaunch>(find.byType(SereneLaunch));
    expect(l.time, 0);
    expect(find.text('app'), findsNothing);
    c.complete(const Text('app'));
    await _frames(t, 200);
  });

  testWidgets('cold: plays the whole bloom to its end before the exit starts', (t) async {
    await t.pumpWidget(SereneBoot(boot: () async => const Text('app')));
    final r = await _watch(t);
    // The text is there in the cold run.
    expect(r.sawLetter, isTrue);
    expect(r.sawMusic, isTrue);
    // The exit begins only when the sequence has reached its end (never earlier).
    expect(r.timeAtExit, isNotNull);
    expect(r.timeAtExit!, closeTo(SereneBoot.coldEnd, 1e-9));
    // The app is only mounted on the still last frame, and exits right after its first frame.
    expect(r.timeAtMount!, closeTo(SereneBoot.coldEnd, 1e-9));
    expect(r.exitAt! - r.mountedAt!, lessThanOrEqualTo(2));
    // Removed only after end + the 250 ms exit.
    expect((r.removedAt! - r.exitAt! + 1) * 16, greaterThanOrEqualTo(SereneBoot.exitDuration.inMilliseconds)); // exitAt is one frame in
    expect(r.removedAt! * 16, greaterThanOrEqualTo((SereneBoot.coldEnd * 1000).round() + 250));
    expect(find.text('app'), findsOneWidget);
    // ignore: avoid_print
    print('cold: end ${SereneBoot.coldEnd}s, exit from frame ${r.exitAt} (${r.exitAt! * 16} ms), overlay gone at ${r.removedAt! * 16} ms');
  });

  testWidgets('warm: second boot plays the flower only, to the warm end, then exits', (t) async {
    await t.pumpWidget(SereneBoot(boot: () async => const Text('first')));
    await _watch(t, app: find.text('first'));
    await unmount(t);

    await t.pumpWidget(SereneBoot(boot: () async => const Text('app')));
    expect(find.byKey(SereneBoot.overlayKey), findsOneWidget);
    expect(t.widget<SereneLaunch>(find.byType(SereneLaunch)).words, isFalse);
    final r = await _watch(t);
    expect(r.sawText, isFalse); // no letters and no "Music"
    expect(r.timeAtExit!, closeTo(SereneBoot.warmEnd, 1e-9));
    expect(r.timeAtMount!, closeTo(SereneBoot.warmEnd, 1e-9));
    expect((r.removedAt! - r.exitAt! + 1) * 16, greaterThanOrEqualTo(250));
    expect(SereneBoot.warmEnd, lessThan(SereneBoot.coldEnd));
    expect(find.text('app'), findsOneWidget);
    // ignore: avoid_print
    print('warm: end ${SereneBoot.warmEnd}s, exit from frame ${r.exitAt} (${r.exitAt! * 16} ms), overlay gone at ${r.removedAt! * 16} ms');
  });

  testWidgets('slow boot: the last frame holds (breath) and the exit waits for boot', (t) async {
    final c = Completer<Widget>();
    await t.pumpWidget(SereneBoot(boot: () => c.future));
    await _frames(t, 300); // ~4.8 s, far past the 0.69 s bloom
    final l = t.widget<SereneLaunch>(find.byType(SereneLaunch));
    expect(l.time, closeTo(SereneBoot.coldEnd, 1e-9));
    expect(l.fade!.value, 1); // not leaving
    expect(find.text('app'), findsNothing);
    expect(find.text('Music'), findsOneWidget); // the finished logo is held
    // It breathes by about 2%, never more.
    expect((l.flowerScale - 1).abs(), lessThanOrEqualTo(0.0201));
    var moved = false;
    for (var i = 0; i < 40; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if ((t.widget<SereneLaunch>(find.byType(SereneLaunch)).flowerScale - l.flowerScale).abs() > 1e-6) moved = true;
    }
    expect(moved, isTrue);
    // Boot returns: only now the app mounts and the overlay leaves.
    c.complete(const Text('app'));
    final r = await _watch(t);
    expect(r.timeAtMount, closeTo(SereneBoot.coldEnd, 1e-9));
    expect(r.exitAt, lessThanOrEqualTo(3));
    expect(r.removedAt, isNotNull);
    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('boot completes early: the app waits for the end, then the overlay goes', (t) async {
    final c = Completer<Widget>();
    await t.pumpWidget(SereneBoot(boot: () => c.future));
    await _frames(t, 10);
    c.complete(const Text('app'));
    await _frames(t, 2);
    expect(find.text('app'), findsNothing); // not mounted on the moving frames
    expect(find.byType(SereneLaunch), findsOneWidget);
    await _frames(t, 300);
    expect(find.byType(SereneLaunch), findsNothing);
    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('the app rises 10 dp while the overlay fades; the whole cold splash is about a second', (t) async {
    const key = ValueKey('the-app');
    await t.pumpWidget(SereneBoot(boot: () async => const SizedBox(key: key, width: 50, height: 50)));
    double top() => t.getTopLeft(find.byKey(key)).dy;
    var sawMid = false;
    var frames = 0;
    double? rest;
    while (find.byType(SereneLaunch).evaluate().isNotEmpty && frames < 200) {
      await t.pump(const Duration(milliseconds: 16));
      frames++;
      if (find.byKey(key).evaluate().isEmpty || find.byType(SereneLaunch).evaluate().isEmpty) continue;
      rest ??= top();
      final f = t.widget<SereneLaunch>(find.byType(SereneLaunch)).fade!.value;
      if (f > 0.05 && f < 0.95) sawMid = true;
    }
    expect(sawMid, isTrue);
    expect(frames * 16, lessThan(1200));
    // Ends at its rest position; it started 10 dp lower.
    expect(top(), closeTo(0, 1e-6));
    expect(rest! - top(), closeTo(10, 0.01));
  });

  testWidgets('the app is never inside an Opacity or a fade, not even during the exit', (t) async {
    const key = ValueKey('the-app');
    await t.pumpWidget(SereneBoot(boot: () async => const SizedBox(key: key, width: 50, height: 50)));
    final bad = find.ancestor(
      of: find.byKey(key),
      matching: find.byWidgetPredicate((w) =>
          w is Opacity || w is FadeTransition || w is AnimatedOpacity || w is ShaderMask || w is BackdropFilter || w is ImageFiltered || w is ColorFiltered),
    );
    var seen = 0;
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 16));
      if (find.byKey(key).evaluate().isNotEmpty) {
        seen++;
        expect(bad, findsNothing, reason: 'frame $i');
      }
    }
    expect(seen, greaterThan(20)); // it was checked through the exit
    // The overlay's own fade is a FadeTransition, and it is NOT above the app.
    expect(find.byType(FadeTransition), findsNothing); // overlay gone by now
  });

  testWidgets('a gate inside the app does not bloom again', (t) async {
    final c = Completer<Widget>();
    await t.pumpWidget(SereneBoot(boot: () => c.future));
    c.complete(_app());
    await _frames(t, 300);
    expect(find.byType(SereneLaunch), findsNothing);
    expect(find.text('app'), findsOneWidget);
    // And right when the app is first built, the gate has no overlay of its own.
    SereneLaunchGate.played = true;
    await t.pumpWidget(_app());
    expect(find.byType(SereneLaunch), findsNothing);
    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('an error shows the error widget (after the bloom)', (t) async {
    await t.pumpWidget(SereneBoot(
      boot: () async => throw StateError('nope'),
      errorBuilder: (e, s) => Text('failed: $e'),
    ));
    await _frames(t, 3);
    expect(find.textContaining('failed'), findsNothing); // the bloom is still playing
    await _frames(t, 300);
    expect(find.byType(SereneLaunch), findsNothing);
    expect(find.textContaining('failed: Bad state: nope'), findsOneWidget);
  });

  testWidgets('an error without errorBuilder shows a plain message', (t) async {
    await t.pumpWidget(SereneBoot(boot: () async => throw StateError('nope')));
    await _frames(t, 300);
    expect(find.text('Serene could not start.'), findsOneWidget);
  });
}
