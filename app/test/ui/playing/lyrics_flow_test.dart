// The lyric preview under the cover (B1) and the end of the lyrics list (B2).
import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show LrcLine, Lyrics;
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_peek.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';

import 'fixtures.dart';

/// Twelve lines, one every second, named L0..L11.
Lyrics lines12() => Lyrics(
      trackId: driftLine.id,
      synced: [for (var i = 0; i < 12; i++) LrcLine(startMs: i * 1000, text: 'L$i')],
      instrumental: false,
    );

PlayerSnapshot at(int ms, {bool playing = true}) => PlayerSnapshot(
      track: driftLine,
      queue: qstate(),
      position: Duration(milliseconds: ms),
      duration: const Duration(seconds: 252),
      playing: playing,
    );

void main() {
  setUpAll(loadInter);

  Future<StreamController<PlayerSnapshot>> openPeek(WidgetTester t) async {
    useMockupView(t);
    final snaps = StreamController<PlayerSnapshot>();
    addTearDown(() {
      unawaited(snaps.close());
    });
    final f = FakeBackend()..lyricsResult = lines12();
    await t.pumpWidget(ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        playerSnapshotProvider.overrideWith((ref) => snaps.stream),
      ],
      child: MaterialApp(
        theme: sereneTheme(),
        home: Scaffold(body: Center(child: LyricsPeek(trackId: driftLine.id, onTap: () {}))),
      ),
    ));
    snaps.add(at(0));
    await t.pump();
    await t.pump();
    return snaps;
  }

  /// The line shown as current (the first text of the settled column), or -1.
  int shown(WidgetTester t) {
    final texts = find.descendant(of: find.byType(LyricsPeek), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data!).toList();
    final cur = texts.where((s) => s.startsWith('L')).toList();
    return cur.isEmpty ? -1 : int.parse(cur.first.substring(1));
  }

  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
  }

  testWidgets('forward, jittery positions never move the line back', (t) async {
    final snaps = await openPeek(t);
    final seen = <int>[];
    // Steps of uneven size, some repeating the same time: never backwards.
    for (final ms in [0, 150, 150, 900, 1000, 1010, 1990, 2000, 2600, 3001, 3001, 4500, 5000]) {
      snaps.add(at(ms));
      await settle(t);
      seen.add(shown(t));
    }
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]), reason: 'line sequence $seen');
    }
    expect(seen.last, 5);
  });

  testWidgets('a 0:00 blip right after open does not make the line flip', (t) async {
    final snaps = await openPeek(t);
    final seen = <int>[];
    // The player reports 0:00 first, then the real spot, and only moves forward.
    for (final ms in [0, 0, 8000, 8100, 8200, 9000]) {
      snaps.add(at(ms));
      await settle(t);
      seen.add(shown(t));
    }
    for (var i = 1; i < seen.length; i++) {
      expect(seen[i], greaterThanOrEqualTo(seen[i - 1]), reason: 'line sequence $seen');
    }
  });

  testWidgets('a real seek back does move the line back', (t) async {
    final snaps = await openPeek(t);
    snaps.add(at(6500));
    await settle(t);
    expect(shown(t), 6);
    snaps.add(at(2200));
    await settle(t);
    expect(shown(t), 2);
  });

  testWidgets('during a change only one line is visible at a time', (t) async {
    final snaps = await openPeek(t);
    snaps.add(at(1100));
    await settle(t);
    snaps.add(at(2100));
    await t.pump();
    var sawBoth = false;
    var sawOne = false;
    for (var i = 0; i < 20; i++) {
      await t.pump(const Duration(milliseconds: 25));
      final ops = find.descendant(of: find.byType(LyricsPeek), matching: find.byType(Opacity)).evaluate().map((e) => (e.widget as Opacity).opacity).toList();
      final visible = ops.where((o) => o > 0.02).length;
      if (visible > 1) sawBoth = true;
      if (visible == 1) sawOne = true;
    }
    expect(sawBoth, isFalse, reason: 'the old and the new line were both visible');
    expect(sawOne, isTrue);
  });

  testWidgets('the last lyric line, scrolled to the end, sits above the progress bar', (t) async {
    useMockupView(t);
    final f = FakeBackend()..lyricsResult = lines12();
    await t.pumpWidget(app(const NowPlayingPage(showLyrics: true), f, at(0)));
    await t.pump();
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
    await t.fling(find.byType(SyncedLyrics), const Offset(0, -2000), 4000);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    final last = t.getRect(find.text('L11'));
    final bar = t.getRect(find.byKey(const ValueKey('np-lyrics-bar')));
    expect(last.bottom, lessThanOrEqualTo(bar.top));
  });
}
