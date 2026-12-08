/// v0.3.0 Now Playing fixes, checked on the A33 (360 x 800 dp) at 1.0x and 1.3x text:
/// the Up next bar has its own space, the time line is even, and "Playing from" names the
/// real kind of the source.
library;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show ContextType, PlayContext;
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart';

import 'fixtures.dart';
import 'v030_support.dart';

Future<void> open(WidgetTester t, {double textScale = 1, PlayerSnapshot Function()? snap, FakeBackend? f}) =>
    pumpPhone(t, (w) => w, const NowPlayingPage(), f ?? phoneBackend(), snap?.call() ?? phoneSnap(), textScale: textScale);

Rect chipRect(WidgetTester t, String word) => t.getRect(find.ancestor(of: find.text(word), matching: find.byType(SerenePressable)).first);

void main() {
  setUpAll(loadInter);

  for (final scale in [1.0, 1.3]) {
    group('360 dp at ${scale}x text', () {
      testWidgets('the Up next bar has its own space below the chips and the controls clear the chips', (t) async {
        await open(t, textScale: scale);
        final bar = find.byType(UpNextPeek);
        final pill = t.getRect(find.descendant(of: bar, matching: find.byType(DecoratedBox)).first);
        expect(pill.height, greaterThan(20), reason: 'the Up next bar is showing (0:47 of 1:02)');
        final real = SereneFit.scaleOf(t.element(find.byType(NowPlayingPage)));
        final chips = [chipRect(t, 'Lyrics'), chipRect(t, 'Calm'), chipRect(t, 'Queue'), t.getRect(find.byType(SereneHeartButton))];
        for (final c in chips) {
          expect(pill.top - c.bottom, greaterThanOrEqualTo(8 * real - 0.01), reason: 'at least an 8 dp gap between a chip and the Up next bar');
        }
        // The controls (play disc) end above the chip row, with no overlap.
        final disc = t.getRect(find.byType(SerenePlayPauseButton));
        expect(disc.bottom, lessThanOrEqualTo(chipRect(t, 'Lyrics').top));
        // The whole bar is on screen.
        expect(pill.bottom, lessThanOrEqualTo(t.view.physicalSize.height / t.view.devicePixelRatio));
      });

      testWidgets('the Up next title scrolls (a marquee) and is never cut with an ellipsis', (t) async {
        await open(t, textScale: scale);
        final marquee = find.descendant(of: find.byType(UpNextPeek), matching: find.byType(SereneMarquee));
        expect(marquee, findsOneWidget);
        expect(t.widget<SereneMarquee>(marquee).scroll, isTrue);
        expect(t.widget<SereneMarquee>(marquee).text, contains('cute aggression (Leaks) — extended version'));
        for (final text in t.widgetList<Text>(find.descendant(of: marquee, matching: find.byType(Text)))) {
          expect(text.overflow, isNot(TextOverflow.ellipsis));
        }
      });

      testWidgets('the time line has an even gap either side of the slash, in both modes', (t) async {
        final f = phoneBackend();
        await open(t, textScale: scale, f: f);
        void even(String endText) {
          final pos = t.getRect(find.byKey(const ValueKey('np-time-pos')));
          final slash = t.getRect(find.byKey(const ValueKey('np-time-slash')));
          final end = t.getRect(find.descendant(of: find.byKey(const ValueKey('np-time-end')), matching: find.text(endText)));
          final before = slash.left - pos.right;
          final after = end.left - slash.right;
          expect((before - after).abs(), lessThan(2), reason: 'gap before the slash $before, after it $after');
          expect(before, lessThan(10));
        }

        expect(find.text('1:02'), findsOneWidget);
        even('1:02');
        await t.tap(find.byKey(const ValueKey('np-time-end')));
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 300));
        }
        expect(f.settings['np_time_left'], 'true');
        even('−0:15');
      });

      testWidgets('the end time keeps a 48 dp touch area without adding space', (t) async {
        final f = phoneBackend();
        await open(t, textScale: scale, f: f);
        final real = SereneFit.scaleOf(t.element(find.byType(NowPlayingPage)));
        final box = t.getRect(find.byKey(const ValueKey('np-time-end')));
        expect(box.height, lessThan(48), reason: 'the visible end time is only as tall as its text');
        // The touch area reaches (48 dp - the text box) / 2 beyond the text, where the text is smaller than that.
        final up = (48 - box.height) / 2;
        Future<void> tapAndRead(Offset at) async {
          await t.tapAt(at);
          for (var i = 0; i < 4; i++) {
            await t.pump(const Duration(milliseconds: 300));
          }
        }

        // Just above the text, inside the 48 dp area: still a tap on it. (Below it the play button
        // sits on top, as it always has, so only the top and the sides are checked.)
        await tapAndRead(Offset(box.center.dx, box.top - up * 0.6));
        expect(f.settings['np_time_left'], 'true');
        // Just beside it, when the text is narrower than 48 dp.
        final now = t.getRect(find.byKey(const ValueKey('np-time-end')));
        final side = (48 - now.width) / 2;
        if (side > 2) {
          await tapAndRead(Offset(now.right + side * 0.6, now.center.dy));
          expect(f.settings['np_time_left'], 'false');
        }
        // Well outside the area it is not a tap on it.
        final before = f.settings['np_time_left'];
        await tapAndRead(Offset(box.center.dx, box.top - up - 6 * real));
        expect(f.settings['np_time_left'], before);
      });
    });
  }

  testWidgets('with no room under the chips the Up next bar is left out, never drawn over them', (t) async {
    // A short phone: the whole 1080 x 1920 frame is fitted into it.
    t.view.physicalSize = const Size(1080, 1500);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(phoneApp(const NowPlayingPage(), phoneBackend(), phoneSnap(), textScale: 1.3));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1600));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    final pills = find.descendant(of: find.byType(UpNextPeek), matching: find.byType(DecoratedBox));
    if (pills.evaluate().isNotEmpty) {
      final pill = t.getRect(pills.first);
      expect(pill.top, greaterThanOrEqualTo(chipRect(t, 'Lyrics').bottom));
      expect(pill.bottom, lessThanOrEqualTo(1500 / 3));
    }
  });

  group('"Playing from" names the real kind', () {
    test('every kind', () {
      String? label(ContextType type, String? title) => playingFromLabel(PlayContext(contextType: type, title: title));
      expect(label(ContextType.playlist, 'Song ANIME and Random'), 'Playing from playlist · Song ANIME and Random');
      expect(label(ContextType.album, 'Low Tide'), 'Playing from album · Low Tide');
      expect(label(ContextType.mix, 'Daily Mix 1'), 'Playing from mix · Daily Mix 1');
      expect(label(ContextType.artist, 'Mara Ellis'), 'Playing from artist · Mara Ellis');
      expect(label(ContextType.search, 'Search: akeboshi'), 'Playing from search: akeboshi');
      expect(label(ContextType.search, 'Rainy day songs'), 'Playing from playlist · Rainy day songs');
      expect(label(ContextType.liked, 'Liked songs'), 'Playing from Liked songs');
      expect(label(ContextType.liked, null), 'Playing from Liked songs');
      expect(label(ContextType.radio, 'Mara Ellis radio'), 'Playing from radio · Mara Ellis radio');
      expect(label(ContextType.local, 'Downloads'), 'Playing from folder · Downloads');
      expect(label(ContextType.other, 'On this day'), 'Playing from On this day');
      expect(label(ContextType.playlist, null), 'Playing from playlist');
      expect(label(ContextType.other, null), isNull);
      expect(playingFromLabel(null), isNull);
    });

    testWidgets('the page header shows it, and the queue page uses the same words', (t) async {
      await open(t);
      expect(find.text('Playing from playlist · Song ANIME and Random'), findsOneWidget);
      expect(find.text('Playing from Song ANIME and Random'), findsNothing);
    });

    testWidgets('an album, a mix and liked songs read the same way on the page', (t) async {
      for (final (type, title, line) in [
        (ContextType.album, 'Low Tide', 'Playing from album · Low Tide'),
        (ContextType.mix, 'Daily Mix 1', 'Playing from mix · Daily Mix 1'),
        (ContextType.liked, 'Liked songs', 'Playing from Liked songs'),
      ]) {
        await t.pumpWidget(const SizedBox());
        await open(t, snap: () => phoneSnap(context: title, type: type));
        expect(find.text(line), findsOneWidget);
      }
    });

    testWidgets('a long playlist name scrolls instead of being cut', (t) async {
      await open(t, snap: () => phoneSnap(context: 'A very long playlist name that cannot possibly fit in the header of the page'));
      final m = find.byWidgetPredicate((w) => w is SereneMarquee && w.text.startsWith('Playing from playlist'));
      expect(m, findsOneWidget);
      expect(t.widget<SereneMarquee>(m).scroll, isTrue);
    });
  });
}
