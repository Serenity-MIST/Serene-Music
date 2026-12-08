// The sign-in link message must be on screen, on top, on a cold start and on a warm
// return, in the real tree shape: MaterialApp.builder > fit > launch gate > messenger,
// with the real AppShell underneath. The messenger draws its own pill, so these
// checks do not depend on whether the shell has a Scaffold.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/device_links.dart';
import 'package:serene_music/core/device/sign_in_link_messenger.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/shell/shell.dart';

const _expired = 'That sign-in link has expired. Ask for a new one.';

Future<void> _pump(
  WidgetTester tester, {
  Stream<String>? results,
  bool gate = false,
  VoidCallback? onSignedIn,
}) async {
  // 360 dp wide phone.
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  SereneLaunchGate.played = false;
  SereneLaunchGate.skipFirstFrameWait = true;
  addTearDown(() => SereneLaunchGate.skipFirstFrameWait = false);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [shellHasTrackProvider.overrideWithValue(true)],
      child: MaterialApp(
        theme: sereneTheme(),
        builder: (context, child) => wrapSignInLinkApp(
          results: results,
          gateEnabled: gate,
          onSignedIn: onSignedIn == null ? null : (_) => onSignedIn(),
          child: child!,
        ),
        home: AppShell(
          miniPlayer: const SizedBox(
            key: Key('mini'),
            height: 60,
            child: Text('mini-player'),
          ),
          pages: const [
            Text('home-root'),
            Text('search-root'),
            Text('library-root'),
            Text('profile-root'),
          ],
        ),
      ),
    ),
  );
}

void _expectVisibleAndUncovered(WidgetTester tester, String text) {
  final msg = find.text(text);
  expect(msg, findsOneWidget);
  // Hit-testable: nothing (bloom, nav, mini player) is drawn over its centre.
  expect(msg.hitTestable(), findsOneWidget);
  final r = tester.getRect(msg);
  final screen = tester.view.physicalSize / tester.view.devicePixelRatio;
  expect(r.left, greaterThanOrEqualTo(0));
  expect(r.right, lessThanOrEqualTo(screen.width));
  // Above the mini player and the nav.
  expect(
    r.bottom,
    lessThanOrEqualTo(
      tester.getTopLeft(find.byKey(const Key('mini'))).dy + 0.01,
    ),
  );
  expect(
    r.bottom,
    lessThanOrEqualTo(tester.getTopLeft(find.byType(SereneNavBar)).dy + 0.01),
  );
  expect(find.byType(SereneNavBar).hitTestable(), findsOneWidget);
}

void main() {
  testWidgets(
    'the message is its own pill: visible and tappable on the real shell at 360 dp, whatever the shell draws',
    (tester) async {
      publishAppMessage(_expired);
      await _pump(tester, results: const Stream<String>.empty());
      await tester.pump();
      await tester.pump(SereneMotion.short);
      await tester.pump(SereneMotion.short);
      _expectVisibleAndUncovered(tester, _expired);
      expect(find.byKey(const Key('sign-in-message')), findsOneWidget);
      // Drawn by the messenger, not by a SnackBar in a ScaffoldMessenger queue.
      expect(find.byType(SnackBar), findsNothing);
      expect(
        tester.view.physicalSize / tester.view.devicePixelRatio,
        const Size(360, 800),
      );
      await tester.pump(kSereneMessageShort);
      await tester.pump(SereneMotion.short);
      await tester.pump(SereneMotion.short);
    },
  );

  testWidgets('cold start: the result was ready before the app mounted', (
    tester,
  ) async {
    publishAppMessage(_expired);
    await _pump(tester, results: const Stream<String>.empty());
    await tester.pump();
    await tester.pump(SereneMotion.short);
    await tester.pump(SereneMotion.short);
    _expectVisibleAndUncovered(tester, _expired);
    // Gone after its 4 s, with no timer left behind.
    await tester.pump(kSereneMessageShort);
    await tester.pump(SereneMotion.short);
    await tester.pump(SereneMotion.short);
    expect(find.text(_expired), findsNothing);
  });

  testWidgets('warm return: the result arrives while the app is open', (
    tester,
  ) async {
    final results = StreamController<String>.broadcast();
    addTearDown(results.close);
    await _pump(tester, results: results.stream);
    await tester.pump();
    expect(find.text(_expired), findsNothing);
    publishAppMessage(_expired);
    results.add(_expired);
    await tester.pump();
    await tester.pump(SereneMotion.short);
    await tester.pump(SereneMotion.short);
    _expectVisibleAndUncovered(tester, _expired);
    // Tapping the pill closes it.
    await tester.tap(find.text(_expired));
    await tester.pump();
    await tester.pump(SereneMotion.short);
    await tester.pump(SereneMotion.short);
    expect(find.text(_expired), findsNothing);
    await tester.pump(kSereneMessageShort);
  });

  testWidgets('the same expired link twice in a row shows twice', (
    tester,
  ) async {
    final results = StreamController<String>.broadcast();
    addTearDown(results.close);
    await _pump(tester, results: results.stream);
    for (var i = 0; i < 2; i++) {
      publishAppMessage(_expired);
      results.add(_expired);
      await tester.pump();
      await tester.pump(SereneMotion.short);
      await tester.pump(SereneMotion.short);
      _expectVisibleAndUncovered(tester, _expired);
      await tester.tap(find.text(_expired));
      await tester.pump();
      await tester.pump(SereneMotion.long);
    }
    await tester.pump(kSereneMessageShort);
  });

  testWidgets('signed in: refreshes the account and says so', (tester) async {
    var refreshed = 0;
    publishAppMessage('signedIn');
    await _pump(
      tester,
      results: const Stream<String>.empty(),
      onSignedIn: () => refreshed++,
    );
    await tester.pump();
    await tester.pump(SereneMotion.short);
    await tester.pump(SereneMotion.short);
    expect(refreshed, 1);
    _expectVisibleAndUncovered(tester, "You're signed in.");
    await tester.pump(kSereneMessageShort);
    await tester.pump(SereneMotion.long);
  });

  testWidgets(
    'with the launch bloom running: waits under it, then shows on top for its full time',
    (tester) async {
      publishAppMessage(_expired);
      await _pump(tester, results: const Stream<String>.empty(), gate: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // The bloom is up and covers the app: no message yet (it would expire unseen).
      expect(find.byType(SereneLaunch), findsOneWidget);
      expect(find.text(_expired), findsNothing);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SereneLaunch), findsOneWidget);
      expect(find.text(_expired), findsNothing);
      // The bloom ends (0.95 s of frames; one frame moves it at most 1/30 s), then the message comes in.
      var frames = 0;
      while (find.byType(SereneLaunch).evaluate().isNotEmpty && frames < 200) {
        expect(
          find.text(_expired),
          findsNothing,
          reason: 'never drawn under the bloom',
        );
        await tester.pump(const Duration(milliseconds: 16));
        frames++;
      }
      expect(find.byType(SereneLaunch), findsNothing);
      await tester.pump(SereneMotion.short);
      await tester.pump(SereneMotion.short);
      _expectVisibleAndUncovered(tester, _expired);
      // It still has most of its 4 s left, so it can be read.
      await tester.pump(const Duration(seconds: 3));
      expect(find.text(_expired), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(SereneMotion.long);
      expect(find.text(_expired), findsNothing);
    },
  );
}
