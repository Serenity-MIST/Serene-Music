/// Shared setup for the v0.3.0 Now Playing checks: the A33 phone (360 x 800 dp at 3x)
/// laid out through SereneFit like the app, at a chosen text size, with made-up data that
/// reproduces the user's screenshot.
library;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show ContextType, LrcLine, Lyrics, QueueView;
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart' show sleepClockProvider;

import 'fixtures.dart';

final muchinnchi = mkTrack('t-muchi', 'Muchinnchi', 'jon-YAKITORY', 'bloom', 62000);
final longNext = mkTrack('t-cute', 'cute aggression (Leaks) — extended version', 'jon-YAKITORY', 'dust', 180000);

Lyrics muchinnchiLyrics() => Lyrics(
      trackId: muchinnchi.id,
      synced: const [
        LrcLine(startMs: 40000, text: "You don't know either"),
        LrcLine(startMs: 46000, text: 'Giving in and letting go'),
        LrcLine(startMs: 52000, text: 'Hold the light a little longer'),
      ],
      instrumental: false,
    );

/// 0:47 of 1:02, playing, from [context] of [type].
PlayerSnapshot phoneSnap({String context = 'Song ANIME and Random', ContextType type = ContextType.playlist, int positionSec = 47}) => PlayerSnapshot(
      track: muchinnchi,
      queue: qstate(context: context, type: type),
      position: Duration(seconds: positionSec),
      duration: const Duration(seconds: 62),
      playing: true,
    );

FakeBackend phoneBackend({bool lyrics = true}) => FakeBackend()
  ..lyricsResult = lyrics ? muchinnchiLyrics() : null
  ..view = QueueView(
    state: qstate(),
    current: entry('q0', muchinnchi),
    upcoming: [entry('q1', longNext), entry('q2', saltAir)],
  );

/// The app's wrapping, [textScale] applied outside SereneFit.
Widget phoneApp(Widget page, FakeBackend f, PlayerSnapshot snap, {double textScale = 1}) => ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        sleepClockProvider.overrideWithValue(() => sleepFixtureNow),
        playerSnapshotProvider.overrideWith((ref) => Stream.value(snap)),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sereneTheme(),
        builder: (c, child) {
          final mq = MediaQuery.of(c);
          return MediaQuery(
            data: mq.copyWith(textScaler: TextScaler.linear(textScale), padding: const EdgeInsets.only(top: 80 / 3), viewPadding: const EdgeInsets.only(top: 80 / 3)),
            child: SereneFit(child: child!),
          );
        },
        home: Material(type: MaterialType.transparency, child: page),
      ),
    );

/// 360 x 800 dp at 3x: the Samsung A33.
void a33View(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 3;
  addTearDown(t.view.reset);
}

/// Pumps [page] on the phone and lets the arrival animation finish.
Future<void> pumpPhone(WidgetTester t, Widget Function(Widget) wrap, Widget page, FakeBackend f, PlayerSnapshot snap, {double textScale = 1}) async {
  a33View(t);
  await t.pumpWidget(wrap(phoneApp(page, f, snap, textScale: textScale)));
  await t.pump();
  await t.pump(const Duration(milliseconds: 1600));
  for (var i = 0; i < 4; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 300));
  }
}
