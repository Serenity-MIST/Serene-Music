import 'dart:typed_data';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_prefs.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_share.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';

import 'fixtures.dart';

ProviderContainer containerFor(FakeBackend f) {
  final c = ProviderContainer(overrides: [playingBackendProvider.overrideWithValue(f)]);
  addTearDown(c.dispose);
  return c;
}

void main() {
  setUpAll(loadInter);

  group('lyrics prefs', () {
    test('defaults: preview on, high contrast off, no offsets', () {
      final c = containerFor(FakeBackend());
      expect(c.read(lyricsPreviewProvider), true);
      expect(c.read(lyricsHighContrastProvider), false);
      expect(c.read(lyricsOffsetsProvider), isEmpty);
    });

    test('reads stored values and writes JSON back', () async {
      final f = FakeBackend()
        ..settings['lyrics_preview'] = 'false'
        ..settings['lyrics_offsets'] = '{"a":500,"b":99999}';
      final c = containerFor(f);
      c.read(lyricsPreviewProvider);
      c.read(lyricsOffsetsProvider);
      await Future<void>.delayed(Duration.zero);
      expect(c.read(lyricsPreviewProvider), false);
      expect(c.read(lyricsOffsetsProvider.notifier).offsetFor('a'), 500);
      expect(c.read(lyricsOffsetsProvider.notifier).offsetFor('b'), 10000);

      await c.read(lyricsHighContrastProvider.notifier).set(true);
      expect(c.read(lyricsHighContrastProvider), true);
      expect(f.settings['lyrics_high_contrast'], 'true');
    });

    test('nudge steps by 250 ms, clamps at 10 s and resets', () async {
      final f = FakeBackend();
      final c = containerFor(f);
      final n = c.read(lyricsOffsetsProvider.notifier);
      await n.nudge('t', lyricsNudgeStepMs);
      await n.nudge('t', lyricsNudgeStepMs);
      expect(n.offsetFor('t'), 500);
      expect(f.settings['lyrics_offsets'], '{"t":500}');
      for (var i = 0; i < 60; i++) {
        await n.nudge('t', lyricsNudgeStepMs);
      }
      expect(n.offsetFor('t'), 10000);
      for (var i = 0; i < 100; i++) {
        await n.nudge('t', -lyricsNudgeStepMs);
      }
      expect(n.offsetFor('t'), -10000);
      await n.reset('t');
      expect(n.offsetFor('t'), 0);
      expect(f.settings['lyrics_offsets'], '{}');
      expect(n.offsetFor('other'), 0);
    });

    test('lyricsClock adds the offset; labels read plainly', () {
      expect(lyricsClock(const Duration(seconds: 10), 500), const Duration(milliseconds: 10500));
      expect(lyricsClock(const Duration(seconds: 10), -2000), const Duration(seconds: 8));
      expect(lyricsOffsetLabel(0), 'In sync');
      expect(lyricsOffsetLabel(500), '+0.5 s');
      expect(lyricsOffsetLabel(250), '+0.25 s');
      expect(lyricsOffsetLabel(-2000), '−2 s');
    });
  });

  group('timing bar', () {
    testWidgets('nudges, shows the offset and resets, with big targets', (t) async {
      useMockupView(t);
      final f = FakeBackend();
      await t.pumpWidget(app(const Center(child: LyricsTimingBar('t-light')), f, null));
      await t.pump();
      expect(find.text('In sync'), findsOneWidget);
      expect(find.text('Reset'), findsNothing);
      for (final label in ['Earlier', 'Later']) {
        final s = t.getSize(find.ancestor(of: find.text(label), matching: find.byType(SerenePressable)).first);
        expect(s.height, greaterThanOrEqualTo(48));
        expect(s.width, greaterThanOrEqualTo(48));
      }
      await t.tap(find.text('Earlier'));
      await t.pump();
      await t.tap(find.text('Earlier'));
      await t.pump();
      expect(find.text('+0.5 s'), findsOneWidget);
      expect(f.settings['lyrics_offsets'], '{"t-light":500}');
      await t.tap(find.text('Later'));
      await t.tap(find.text('Later'));
      await t.tap(find.text('Later'));
      await t.pump();
      expect(find.text('−0.25 s'), findsOneWidget);
      final reset = find.text('Reset');
      await t.pump(const Duration(milliseconds: 300));
      expect(t.getSize(find.ancestor(of: reset, matching: find.byType(SerenePressable)).first).height, greaterThanOrEqualTo(48));
      await t.tap(reset);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('In sync'), findsOneWidget);
    });
  });

  group('calm', () {
    Finder scrim() => find.byKey(const ValueKey('calm-scrim'));
    Future<void> openCalmPage(WidgetTester t, FakeBackend f, {int sec = 30}) async {
      useMockupView(t);
      await t.pumpWidget(app(const CalmModePage(animate: false), f, nowPlayingSnap(positionSec: sec), scaffold: false));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.pump(const Duration(seconds: 1));
    }

    double opacityOf(WidgetTester t, String text) =>
        t.widget<AnimatedOpacity>(find.ancestor(of: find.text(text), matching: find.byType(AnimatedOpacity)).first).opacity;

    testWidgets('high contrast off: ink text, no scrim; current clear, next soft, past faded', (t) async {
      final f = FakeBackend()..lyricsResult = calmLyrics();
      await openCalmPage(t, f);
      expect(scrim(), findsNothing);
      final style = t.widget<Text>(find.text('Let the water find its way')).style!;
      expect(style.color, isNot(const Color(0xFFFFFFFF)));
      expect(opacityOf(t, 'Let the water find its way'), 1);
      expect(opacityOf(t, 'Every wave goes back to calm'), 0.5);
      expect(opacityOf(t, 'Hold the light a little longer'), lessThan(0.5));
    });

    testWidgets('high contrast on: solid white, stronger shadow and a scrim', (t) async {
      final f = FakeBackend()
        ..lyricsResult = calmLyrics()
        ..settings['lyrics_high_contrast'] = 'true';
      await openCalmPage(t, f);
      expect(scrim(), findsOneWidget);
      final style = t.widget<Text>(find.text('Let the water find its way')).style!;
      expect(style.color, const Color(0xFFFFFFFF));
      expect(style.shadows!.length, greaterThan(1));
    });

    testWidgets("a song's offset moves the current line", (t) async {
      final f = FakeBackend()
        ..lyricsResult = calmLyrics()
        ..settings['lyrics_offsets'] = '{"t-drift":10000}';
      await openCalmPage(t, f); // 30 s + 10 s = 40 s: the third line
      expect(opacityOf(t, 'Every wave goes back to calm'), 1);
      expect(opacityOf(t, 'Let the water find its way'), lessThan(0.5));
    });
  });

  group('share picker', () {
    final lyrics = firstLightLyrics();

    Future<(List<(Uint8List, String)>, List<String>)> open(WidgetTester t) async {
      useMockupView(t);
      final shared = <(Uint8List, String)>[];
      final copied = <String>[];
      await t.pumpWidget(ProviderScope(
        overrides: [
          lyricsSharerProvider.overrideWithValue((png, cap) async => shared.add((png, cap))),
          lyricsCopierProvider.overrideWithValue((s) async => copied.add(s)),
        ],
        child: MaterialApp(home: LyricsSharePage(track: firstLight, lines: shareableLines(lyrics))),
      ));
      await t.pump();
      return (shared, copied);
    }

    testWidgets('lists the lines and stops at five', (t) async {
      await open(t);
      expect(find.text('Morning comes in slow'), findsOneWidget);
      expect(find.text('Share lyrics'), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        await t.tap(find.byKey(ValueKey('share-line-$i')));
        await t.pump();
      }
      // Six lines exist; the sixth tap is refused.
      expect(find.text('5 of 5'), findsOneWidget);
      expect(find.textContaining('Up to 5 lines'), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('share-line-0')));
      await t.pump();
      expect(find.text('4 of 5'), findsOneWidget);
    });

    testWidgets('Share renders the card and calls the sharer', (t) async {
      final (shared, copied) = await open(t);
      await t.tap(find.byKey(const ValueKey('share-line-1')));
      await t.tap(find.byKey(const ValueKey('share-line-0')));
      await t.pump();
      await t.runAsync(() async {
        await t.tap(find.text('Share'));
        for (var i = 0; i < 100 && shared.isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await t.pump();
      expect(shared, hasLength(1));
      expect(shared.first.$1.take(4), [0x89, 0x50, 0x4E, 0x47]); // PNG
      expect(shared.first.$2, 'First Light · Mara Ellis');

      await t.tap(find.text('Copy text'));
      await t.pump();
      expect(copied.single, 'Morning comes in slow\nThrough the window, soft and gold\n\nFirst Light · Mara Ellis');
      expect(find.text('Copied'), findsOneWidget);
    });

    testWidgets('Share does nothing until a line is picked', (t) async {
      final (shared, _) = await open(t);
      await t.tap(find.text('Share'));
      await t.pump();
      expect(shared, isEmpty);
    });
  });
}
