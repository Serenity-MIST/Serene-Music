import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_peek.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_prefs.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_share.dart';
import 'package:serene_music/ui/mobile/playing/menu_sheet.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/playing.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'fixtures.dart';

void main() {
  setUpAll(loadInter);

  Future<void> openPage(WidgetTester t, FakeBackend f, PlayerSnapshot snap, {bool lyrics = false}) async {
    useMockupView(t);
    await t.pumpWidget(app(NowPlayingPage(showLyrics: lyrics), f, snap, scaffold: false));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1600));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  Color colourOf(WidgetTester t, String text) => t
      .widget<AnimatedDefaultTextStyle>(find.ancestor(of: find.text(text), matching: find.byType(AnimatedDefaultTextStyle)).first)
      .style
      .color!;

  group('lyrics view', () {
    testWidgets('line states: current clear, next soft, past faded (#37)', (t) async {
      final f = FakeBackend()..lyricsResult = firstLightLyrics();
      await openPage(t, f, lyricsSnap(positionSec: 40), lyrics: true);
      expect(colourOf(t, "I don't need to know"), SereneColors.amber);
      expect(colourOf(t, 'Where the quiet roads will go'), SereneColors.ink70);
      expect(colourOf(t, 'Just stay a little while'), SereneColors.ink52);
      expect(colourOf(t, 'Through the window, soft and gold'), SereneColors.ink3);
    });

    testWidgets("the song's offset moves the current line (#43)", (t) async {
      final f = FakeBackend()
        ..lyricsResult = firstLightLyrics()
        ..settings['lyrics_offsets'] = '{"t-light":6000}'; // 40 s + 6 s = 46 s
      await openPage(t, f, lyricsSnap(positionSec: 40), lyrics: true);
      expect(colourOf(t, 'Where the quiet roads will go'), SereneColors.amber);
    });

    testWidgets('the Timing toggle shows the timing bar and nudging saves', (t) async {
      final f = FakeBackend()..lyricsResult = firstLightLyrics();
      await openPage(t, f, lyricsSnap(positionSec: 40), lyrics: true);
      expect(find.byType(LyricsTimingBar), findsNothing);
      await t.tap(find.text('Timing'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(LyricsTimingBar), findsOneWidget);
      await t.tap(find.text('Earlier'));
      await t.pump();
      expect(f.settings['lyrics_offsets'], '{"t-light":250}');
      await t.tap(find.text('Timing'));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(LyricsTimingBar), findsNothing);
    });

    testWidgets('no Timing toggle without synced lyrics', (t) async {
      await openPage(t, FakeBackend(), lyricsSnap(positionSec: 40), lyrics: true);
      expect(find.text('Timing'), findsNothing);
    });
  });

  group('menu', () {
    Future<void> openMenu(WidgetTester t, FakeBackend f) async {
      useMockupView(t);
      await t.pumpWidget(app(Consumer(builder: (c, ref, _) => TextButton(onPressed: () => showPlayingMenu(c, ref), child: const Text('open'))), f, nowPlayingSnap()));
      await t.pump();
      await t.tap(find.text('open'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 800));
    }

    testWidgets('Share lyrics opens the picker when lyrics exist', (t) async {
      final f = FakeBackend()..lyricsResult = calmLyrics();
      await openMenu(t, f);
      await t.pump(const Duration(milliseconds: 200));
      await t.ensureVisible(find.text('Share lyrics'));
      await t.tap(find.text('Share lyrics'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 800));
      expect(find.byType(LyricsSharePage), findsOneWidget);
    });

    testWidgets('Share lyrics does nothing without lyrics', (t) async {
      await openMenu(t, FakeBackend());
      await t.ensureVisible(find.text('Share lyrics'));
      await t.tap(find.text('Share lyrics'), warnIfMissed: false);
      await t.pump(const Duration(milliseconds: 800));
      expect(find.byType(LyricsSharePage), findsNothing);
    });

    testWidgets('High-contrast lyrics toggles and remembers', (t) async {
      final f = FakeBackend();
      await openMenu(t, f);
      expect(find.text('Off'), findsOneWidget);
      await t.ensureVisible(find.text('High-contrast lyrics'));
      await t.tap(find.text('High-contrast lyrics'));
      await t.pump();
      expect(f.settings['lyrics_high_contrast'], 'true');
      expect(find.text('On'), findsOneWidget);
    });
  });

  group('cover view', () {
    testWidgets('lyric preview shows the current line and the next one soft (#42)', (t) async {
      final f = FakeBackend()..lyricsResult = firstLightLyrics();
      await openPage(t, f, lyricsSnap(positionSec: 40));
      expect(find.byType(LyricsPeek), findsOneWidget);
      expect(find.text("I don't need to know"), findsOneWidget);
      expect(find.text('Where the quiet roads will go'), findsOneWidget);
      // Between the cover and the title, clear of the times line and controls.
      final peek = t.getRect(find.byType(LyricsPeek));
      expect(peek.bottom, lessThanOrEqualTo(t.getRect(find.text('First Light')).top));
      await t.tap(find.byType(LyricsPeek));
      for (var i = 0; i < 4; i++) {
        await t.pump(const Duration(milliseconds: 300));
      }
      expect(find.text('Timing'), findsOneWidget); // now in the lyrics view
    });

    testWidgets('no preview when switched off, or without synced lyrics', (t) async {
      final off = FakeBackend()
        ..lyricsResult = firstLightLyrics()
        ..settings['lyrics_preview'] = 'false';
      await openPage(t, off, lyricsSnap(positionSec: 40));
      expect(find.byType(LyricsPeek), findsNothing);
      await openPage(t, FakeBackend(), lyricsSnap(positionSec: 40));
      expect(find.byType(LyricsPeek), findsNothing);
    });

    testWidgets('swiping the cover skips; the ring band does not (#28)', (t) async {
      final f = FakeBackend();
      await openPage(t, f, nowPlayingSnap());
      final disc = find.byKey(const ValueKey('np-cover-gestures'));
      await t.fling(disc, const Offset(-300, 0), 1000);
      await t.pump();
      expect(f.calls, ['next']);
      await t.fling(disc, const Offset(300, 0), 1000);
      await t.pump();
      expect(f.calls, ['next', 'previous']);
      f.calls.clear();
      // A swipe that starts in the ring band seeks instead.
      final c = t.getCenter(disc);
      await t.flingFrom(c + Offset(dp(380), 0), const Offset(0, -80), 1000);
      await t.pump();
      expect(f.calls.where((e) => e == 'next' || e == 'previous'), isEmpty);
      expect(f.calls.any((e) => e.startsWith('seek')), isTrue, reason: '${f.calls}');
      await t.pump(const Duration(seconds: 3)); // the seek hold-over timer
    });

    testWidgets('long-pressing the cover opens quick actions (#35)', (t) async {
      final f = FakeBackend()..lyricsResult = firstLightLyrics();
      await openPage(t, f, nowPlayingSnap());
      await t.longPress(find.byKey(const ValueKey('np-cover-gestures')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 800));
      for (final l in ['Lyrics', 'Share', 'Switch source']) {
        expect(find.text(l), findsWidgets, reason: l);
      }
      expect(find.text('Sleep timer'), findsNothing);
    });

    testWidgets('quick actions: Lyrics shows the lyrics view', (t) async {
      final f = FakeBackend()..lyricsResult = firstLightLyrics();
      await openPage(t, f, lyricsSnap(positionSec: 40));
      expect(find.text('Timing'), findsNothing);
      await t.longPress(find.byKey(const ValueKey('np-cover-gestures')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 800));
      await t.tap(find.text('Lyrics').last);
      await t.pump();
      await t.pump(const Duration(milliseconds: 1000));
      expect(find.text('Timing'), findsOneWidget);
    });
  });

  group('mini player', () {
    testWidgets('swiping up opens Now Playing the same way a tap does (#28)', (t) async {
      useMockupView(t);
      await t.pumpWidget(app(const PlayingMiniPlayer(), FakeBackend(), nowPlayingSnap()));
      await t.pump();
      await t.fling(find.byType(MiniPlayer), const Offset(0, -300), 1000);
      await t.pump();
      await t.pump(const Duration(milliseconds: 900));
      expect(find.byType(NowPlayingPage), findsOneWidget);
    });
  });
}
