/// Now Playing: one swipe closes it, the lyrics-view times sit above the
/// controls, and a paused page draws no frames.
library;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/scheduler.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart' show sleepClockProvider;

import 'fixtures.dart';

/// A page with an "open" button that pushes Now Playing, so closing is real.
/// [width] dp wide, laid out through SereneFit like the app, at [textScale].
Widget host(FakeBackend f, PlayerSnapshot snap, {double textScale = 1}) => ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        sleepClockProvider.overrideWithValue(() => sleepFixtureNow),
        playerSnapshotProvider.overrideWith((ref) => Stream.value(snap)),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sereneTheme(),
        builder: (c, child) => MediaQuery(
          data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(textScale)),
          child: SereneFit(child: child!),
        ),
        home: Builder(
          builder: (context) => Material(
            child: Center(child: TextButton(onPressed: () => openNowPlaying(context), child: const Text('open'))),
          ),
        ),
      ),
    );

/// 360 x 780 dp at 3x.
void phoneView(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2340);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

Future<void> openNp(WidgetTester t) async {
  await t.tap(find.text('open'));
  await t.pump();
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

PlayerSnapshot paused() => nowPlayingSnap().copyWith(playing: false);

void main() {
  setUpAll(loadInter);

  group('close in one swipe', () {
    Future<void> opened(WidgetTester t, {PlayerSnapshot? snap, FakeBackend? f}) async {
      phoneView(t);
      await t.pumpWidget(host(f ?? FakeBackend(), snap ?? nowPlayingSnap()));
      await t.pump();
      await openNp(t);
      expect(find.byType(NowPlayingPage), findsOneWidget);
    }

    testWidgets('one fling down from the title area closes it', (t) async {
      await opened(t);
      // The title sits at about 1170 mockup px of 1920.
      final size = t.view.physicalSize / t.view.devicePixelRatio;
      await t.flingFrom(Offset(size.width / 2, size.height * 0.62), const Offset(0, 300), 1000);
      await settle(t);
      expect(find.byType(NowPlayingPage), findsNothing);
    });

    testWidgets('one fling down from the cover closes it', (t) async {
      await opened(t);
      final size = t.view.physicalSize / t.view.devicePixelRatio;
      await t.flingFrom(Offset(size.width / 2, size.height * 0.31), const Offset(0, 300), 1000);
      await settle(t);
      expect(find.byType(NowPlayingPage), findsNothing);
    });

    testWidgets('a slow drag past a quarter of the height closes it, a short one springs back', (t) async {
      await opened(t);
      final size = t.view.physicalSize / t.view.devicePixelRatio;
      final from = Offset(size.width / 2, size.height * 0.62);
      // Short and slow: back to rest.
      var g = await t.startGesture(from);
      await g.moveBy(const Offset(0, 40));
      await t.pump(const Duration(milliseconds: 400));
      await g.up();
      await settle(t);
      expect(find.byType(NowPlayingPage), findsOneWidget);
      // Long and slow: closes.
      g = await t.startGesture(from);
      for (var i = 0; i < 10; i++) {
        await g.moveBy(Offset(0, size.height * 0.03));
        await t.pump(const Duration(milliseconds: 100));
      }
      await t.pump(const Duration(milliseconds: 500));
      await g.up();
      await settle(t);
      expect(find.byType(NowPlayingPage), findsNothing);
    });

    testWidgets('a ring drag still seeks and does not close the page', (t) async {
      final f = FakeBackend();
      await opened(t, f: f);
      // The ring: centred on the cover, radius 412/844 of its box (see now_playing.dart).
      final ringBox = find.byKey(const ValueKey('np-ring-seek'));
      expect(ringBox, findsOneWidget);
      final rect = t.getRect(ringBox);
      final r = rect.width * 412 / 844;
      final start = rect.center + Offset(r, 0); // 3 o'clock, on the ring
      final g = await t.startGesture(start);
      await g.moveBy(const Offset(0, 40));
      await t.pump();
      await g.moveBy(const Offset(-10, 60));
      await t.pump();
      await g.up();
      await t.pump(const Duration(milliseconds: 300));
      expect(f.calls.where((c) => c.startsWith('seek')), isNotEmpty);
      expect(find.byType(NowPlayingPage), findsOneWidget);
      await t.pump(const Duration(seconds: 3)); // the seek's hold-the-spot timer
    });

    testWidgets('in the lyrics view a pull down at the top of the lines closes it', (t) async {
      final f = FakeBackend()..lyricsResult = firstLightLyrics();
      phoneView(t);
      // Before the first line: the lines rest at their top.
      await t.pumpWidget(host(f, lyricsSnap(positionSec: 1)));
      await t.pump();
      await t.tap(find.text('open'));
      await t.pump();
      await settle(t);
      await t.tap(find.text('Lyrics'));
      await settle(t);
      final size = t.view.physicalSize / t.view.devicePixelRatio;
      await t.flingFrom(Offset(size.width / 2, size.height * 0.4), const Offset(0, 300), 1000);
      await settle(t);
      expect(find.byType(NowPlayingPage), findsNothing);
    });
  });

  group('lyrics view times', () {
    testWidgets('bar and both times clear the play button at 360 dp and 1.3x text', (t) async {
      phoneView(t);
      final f = FakeBackend()..lyricsResult = firstLightLyrics();
      await t.pumpWidget(host(f, lyricsSnap(positionSec: 192), textScale: 1.3));
      await t.pump();
      await t.tap(find.text('open'));
      await t.pump();
      await settle(t);
      await t.tap(find.text('Lyrics'));
      await settle(t);

      final pos = find.byKey(const ValueKey('np-lyrics-pos'));
      final end = find.byKey(const ValueKey('np-time-end'));
      final bar = find.byKey(const ValueKey('np-lyrics-bar'));
      final play = find.byType(SerenePlayPauseButton);
      expect(pos, findsOneWidget);
      expect(end, findsOneWidget);
      expect(play, findsOneWidget);

      final playRect = t.getRect(play).inflate(4);
      final endText = find.descendant(of: end, matching: find.byType(Text));
      expect(endText, findsWidgets);
      for (final rect in [t.getRect(pos), t.getRect(endText.first), t.getRect(end), t.getRect(bar)]) {
        expect(rect.overlaps(playRect), isFalse, reason: '$rect touches the play button $playRect');
      }
      // A visible gap between the times and the button.
      expect(playRect.top - t.getRect(endText.first).bottom, greaterThan(8));
      expect(playRect.top - t.getRect(pos).bottom, greaterThan(8));

      // Nothing cut: one line each, inside the screen, no overflow.
      final size = t.view.physicalSize / t.view.devicePixelRatio;
      RenderParagraph para(Finder f) => t.renderObject<RenderParagraph>(f);
      expect(para(pos).didExceedMaxLines, isFalse);
      expect(para(endText.first).didExceedMaxLines, isFalse);
      expect(t.getRect(pos).left, greaterThanOrEqualTo(0));
      expect(t.getRect(endText.first).right, lessThanOrEqualTo(size.width));
      expect(t.getRect(pos).right, lessThan(t.getRect(endText.first).left));
      // Steady-width numbers.
      expect(t.widget<Text>(pos).style!.fontFeatures, isNotNull);
      expect(t.takeException(), isNull);
    });
  });

  group('cover view times', () {
    testWidgets('both times share one style and sit clear of the play button at 360 dp, 1.3x', (t) async {
      phoneView(t);
      await t.pumpWidget(host(FakeBackend(), nowPlayingSnap(), textScale: 1.3));
      await t.pump();
      await openNp(t);
      final pos = find.byKey(const ValueKey('np-time-pos'));
      final end = find.byKey(const ValueKey('np-time-end'));
      final endText = find.descendant(of: end, matching: find.byType(Text)).first;
      final a = t.widget<Text>(pos).style!;
      final b = t.widget<Text>(endText).style!;
      expect(b.fontSize, a.fontSize);
      expect(b.color, a.color);
      expect(b.fontWeight, a.fontWeight);
      expect(b.fontFamily, a.fontFamily);
      expect(b.fontFeatures, isNotNull);
      // On one line, in order.
      expect(t.getRect(pos).right, lessThanOrEqualTo(t.getRect(endText).left));
      expect((t.getRect(pos).center.dy - t.getRect(endText).center.dy).abs(), lessThan(2));
      final play = t.getRect(find.byType(SerenePlayPauseButton));
      expect(play.top - t.getRect(endText).bottom, greaterThanOrEqualTo(8));
      expect(play.top - t.getRect(pos).bottom, greaterThanOrEqualTo(8));
      // The 48 dp touch area is invisible (it reaches out past the text, see v030_now_playing_test.dart).
      expect(t.takeException(), isNull);
    });
  });

  group('idle', () {
    testWidgets('a paused Now Playing schedules no frames; playing ticks', (t) async {
      phoneView(t);
      await t.pumpWidget(host(FakeBackend(), paused()));
      await t.pump();
      await openNp(t);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 2));
      }
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'something still animates while paused');
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });

    testWidgets('a slow phone, with the animations off, draws nothing between updates while playing', (t) async {
      phoneView(t);
      t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await t.pumpWidget(host(FakeBackend(), nowPlayingSnap()));
      await t.pump();
      await openNp(t);
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(seconds: 2));
      }
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
      expect(t.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('the turning cover and the ring paint only themselves', (t) async {
      phoneView(t);
      final f = FakeBackend()..settings['cover_spin'] = 'true';
      await t.pumpWidget(host(f, nowPlayingSnap()));
      await t.pump();
      await openNp(t);
      await t.pump(const Duration(seconds: 3));
      var painted = 0;
      debugOnProfilePaint = (_) => painted++;
      for (var i = 0; i < 30; i++) {
        await t.pump(const Duration(microseconds: 16667));
      }
      debugOnProfilePaint = null;
      // The whole page is about 60 painted objects a frame.
      expect(painted / 30, lessThan(8));
      expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0), reason: 'the cover turns');
    });

    final longTrack = mkTrack('t-long-title', 'A very long song title that will never fit on one line of this phone screen', 'An artist with an equally long name that needs to scroll too', 'lowTide', 252000);

    testWidgets('a paused page with a title that needs scrolling schedules no frames', (t) async {
      phoneView(t);
      await t.pumpWidget(host(FakeBackend(), paused().copyWith(track: () => longTrack)));
      await t.pump();
      await openNp(t);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(seconds: 2));
      }
      expect(find.byType(NowPlayingPage), findsOneWidget);
      expect(t.binding.hasScheduledFrame, isFalse, reason: 'a marquee still ticks while paused');
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });

    testWidgets('while playing a long title scrolls (more tickers than a short one)', (t) async {
      phoneView(t);
      await t.pumpWidget(host(FakeBackend(), nowPlayingSnap()));
      await t.pump();
      await openNp(t);
      for (var i = 0; i < 3; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      final shortCount = SchedulerBinding.instance.transientCallbackCount;
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(host(FakeBackend(), nowPlayingSnap().copyWith(track: () => longTrack)));
      await t.pump();
      await openNp(t);
      for (var i = 0; i < 3; i++) {
        await t.pump(const Duration(seconds: 1));
      }
      expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(shortCount));
    });

    testWidgets('while playing the ring keeps ticking', (t) async {
      phoneView(t);
      await t.pumpWidget(host(FakeBackend(), nowPlayingSnap()));
      await t.pump();
      await openNp(t);
      await t.pump(const Duration(seconds: 2));
      expect(t.binding.hasScheduledFrame, isTrue);
      expect(SchedulerBinding.instance.transientCallbackCount, greaterThan(0));
    });
  });
}
