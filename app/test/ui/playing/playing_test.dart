import 'dart:math' as math;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/playing.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/parts.dart' show RingSeek;
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/car_mode.dart';
import 'package:serene_music/ui/mobile/playing/menu_sheet.dart';
import 'package:serene_music/ui/mobile/playing/queue_sheet.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart';
import 'package:serene_music/ui/mobile/playing/source_sheet.dart';

import 'fixtures.dart';

PlayerSnapshot playing({String? error, bool sleepEnd = false, Duration? sleep}) =>
    nowPlayingSnap(error: error, sleepEnd: sleepEnd, sleep: sleep);


/// Matches a semantics label that starts with [l] (chips add their text to it).
Finder sem(String l) => find.bySemanticsLabel(RegExp("^${RegExp.escape(l)}"));

void main() {
  setUpAll(loadInter);

  semTest('mini player hides when nothing plays', (t) async {
    useMockupView(t);
    await t.pumpWidget(app(const PlayingMiniPlayer(), FakeBackend(), null));
    await t.pump();
    expect(find.byType(MiniPlayer), findsNothing);
  });

  semTest('mini player shows track and toggles play', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const PlayingMiniPlayer(), f, playing()));
    await t.pump();
    expect(find.text('Drift Line'), findsOneWidget);
    await t.tap(sem('Pause').first);
    expect(f.calls, ['playPause']);
  });

  semTest('mini player swipe left skips next', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const PlayingMiniPlayer(), f, playing()));
    await t.pump();
    await t.fling(find.byType(MiniPlayer), const Offset(-300, 0), 1000);
    await t.pump();
    expect(f.calls, contains('next'));
  });

  semTest('mini player artist tap does not open Now Playing', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const PlayingMiniPlayer(), f, playing()));
    await t.pump();
    await t.tap(find.text('Mara Ellis'));
    await t.pump(const Duration(milliseconds: 800));
    expect(find.byType(NowPlayingPage), findsNothing);
    expect(t.takeException(), isNull);
  });

  Future<void> openPage(WidgetTester t, FakeBackend f, PlayerSnapshot s, {Widget page = const NowPlayingPage()}) async {
    await t.pumpWidget(app(page, f, s, scaffold: false));
    await t.pump();
    await t.pump(const Duration(milliseconds: 1600));
    await t.pump(const Duration(milliseconds: 200));
  }

  test('plainPlaybackError never lets raw engine text through', () {
    expect(plainPlaybackError('tcp: ffurl_read returned 0xffffff92'), 'Connection dropped, retrying…');
    expect(plainPlaybackError('Connection reset by peer'), 'Connection dropped, retrying…');
    expect(plainPlaybackError('Something odd happened inside'), 'Playback hiccup');
    expect(plainPlaybackError('Source is slow'), 'Playback hiccup');
  });

  semTest('Now Playing shows context, controls and error', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await openPage(t, f, playing(error: 'Source is slow'));
    expect(find.text('Playing from mix · Daily Mix 1'), findsOneWidget);
    expect(find.text('Drift Line'), findsOneWidget);
    expect(find.text('Mara Ellis'), findsWidgets);
    expect(find.text('Playback hiccup'), findsOneWidget); // never the raw engine text
    expect(find.text('Source is slow'), findsNothing);
    expect(find.text('1:16'), findsOneWidget);
    expect(find.text('4:12'), findsOneWidget);
    for (final l in ['Shuffle', 'Previous', 'Pause', 'Next', 'Repeat', 'More']) {
      expect(sem(l), findsWidgets, reason: l);
    }
    for (final l in ['Lyrics', 'Calm', 'Queue']) {
      expect(find.text(l), findsOneWidget, reason: l);
    }
    await t.tap(sem('Shuffle').first);
    await t.tap(sem('Repeat').first);
    await t.tap(sem('Next').first);
    await t.tap(sem('Pause').first);
    expect(f.calls, containsAll(['shuffle true', 'repeat RepeatMode.all', 'next', 'playPause']));
  });

  semTest('Now Playing like toggles', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await openPage(t, f, playing());
    await t.tap(sem('Like').first);
    await t.pump();
    expect(f.calls, contains('like true'));
  });

  // The menu on its own (no Now Playing page), so these tests do not depend on it.
  Future<void> openMenu(WidgetTester t, FakeBackend f) async {
    await t.pumpWidget(app(Consumer(builder: (c, ref, _) => TextButton(onPressed: () => showPlayingMenu(c, ref), child: const Text('open'))), f, playing()));
    await t.pump();
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
  }

  semTest('Now Playing menu lists the tools', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await openMenu(t, f);
    for (final l in ['Sleep timer', 'Alarm', 'Switch source', 'Car mode', 'Share', 'Start radio', 'Add to playlist']) {
      expect(find.text(l), findsOneWidget, reason: l);
    }
  });

  semTest('Start radio seeds a radio from the playing song and closes the menu', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await openMenu(t, f);
    await t.tap(find.text('Start radio'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
    expect(f.calls, contains('radio t-drift'));
    expect(find.text('Start radio'), findsNothing);
    expect(find.text('Radio started'), findsOneWidget);
  });

  semTest('Add to playlist closes the menu then opens the picker', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await openMenu(t, f);
    await t.ensureVisible(find.text('Add to playlist'));
    await t.tap(find.text('Add to playlist'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 800));
    expect(find.text('Sleep timer'), findsNothing);
    expect(find.text('Start radio'), findsNothing);
    expect(t.takeException(), isNull);
    // No core in tests: the picker reached Browse and showed its load-failure toast.
    expect(find.text("Couldn't load your playlists."), findsOneWidget);
  });

  semTest('lyrics chip shows lines that follow position; tap seeks', (t) async {
    useMockupView(t);
    final f = FakeBackend()
      ..lyricsResult = const Lyrics(
        trackId: 'x',
        synced: [
          LrcLine(startMs: 0, text: 'first line'),
          LrcLine(startMs: 40000, text: 'second line'),
          LrcLine(startMs: 90000, text: 'third line'),
        ],
        instrumental: false,
      );
    await openPage(t, f, playing());
    await t.tap(find.text('Lyrics'));
    for (var i = 0; i < 12; i++) {
      await t.pump(const Duration(milliseconds: 200));
    }
    expect(find.text('second line'), findsOneWidget);
    await t.tap(find.text('third line'));
    expect(f.calls, contains('seek 90000'));
    expect(sem('Hide lyrics'), findsWidgets);
  });

  semTest('lyrics fallbacks: instrumental, plain, none', (t) async {
    useMockupView(t);
    final f = FakeBackend()..lyricsResult = const Lyrics(trackId: 'x', synced: [], instrumental: true);
    await openPage(t, f, playing(), page: const NowPlayingPage(showLyrics: true));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Instrumental'), findsOneWidget);

    final g = FakeBackend()..lyricsResult = const Lyrics(trackId: 'x', synced: [], plain: 'just words', instrumental: false);
    await openPage(t, g, playing(), page: const NowPlayingPage(showLyrics: true));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('just words'), findsOneWidget);

    await openPage(t, FakeBackend(), playing(), page: const NowPlayingPage(showLyrics: true));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('No lyrics for this song'), findsOneWidget);
  });


  semTest('queue lists now playing and up next, and clears', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    expect(find.text('Now playing'), findsOneWidget);
    expect(find.text('Salt Air'), findsOneWidget);
    expect(find.text('Green Hour'), findsOneWidget);
    expect(find.text('Paper Lanterns'), findsOneWidget);
    expect(find.text('Playing from mix · Daily Mix 1'), findsOneWidget);
    await t.tap(find.text('Clear'));
    await t.pump();
    expect(f.calls, contains('clear'));
  });

  semTest('queue swipe removes a song', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    await t.drag(find.text('Green Hour'), const Offset(-500, 0));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(seconds: 1));
    }
    expect(f.calls, contains('remove q2'));
  });

  semTest('a queue row long-press opens Add to playlist', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const QueuePage(), f, queueSnap(), scaffold: false));
    await t.pump();
    await t.pump();
    await t.longPress(find.text('Green Hour'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    // Browse's picker runs: with no core here it answers with its error toast.
    expect(find.textContaining("Couldn't load your playlists"), findsOneWidget);
  });

  semTest('sleep sheet presets, end of song and cancel', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const SleepSheet(), f, playing(sleep: const Duration(minutes: 23, seconds: 41))));
    await t.pump();
    expect(find.text('23:41'), findsOneWidget);
    expect(find.text('Music stops at 23:26'), findsOneWidget);
    expect(find.text('Fades out over the last 30 seconds'), findsOneWidget);
    await t.tap(find.text('30 min'));
    await t.tap(find.text('End of this song'));
    await t.tap(find.text('Turn off'));
    expect(f.calls, ['sleep 30', 'sleepEnd', 'sleepCancel']);
  });

  for (final c in const {'120': 'Fades out over the last 2 minutes', '60': 'Fades out over the last minute', '45': 'Fades out over the last 45 seconds', '0': 'Stops without fading'}.entries) {
    semTest('sleep sheet fade line follows the setting (${c.key} s)', (t) async {
      useMockupView(t);
      final f = FakeBackend()..settings['sleep_fade_seconds'] = c.key;
      await t.pumpWidget(app(const SleepSheet(), f, playing(sleep: const Duration(minutes: 23, seconds: 41))));
      await t.pump();
      await t.pump();
      expect(find.text(c.value), findsOneWidget);
    });
  }

  semTest('switch source shows names and health, picks and resets', (t) async {
    useMockupView(t);
    final f = FakeBackend()..cands = candidateFixtures();
    await t.pumpWidget(app(const SourceSheet(), f, playing()));
    await t.pump();
    await t.pump();
    expect(find.textContaining('Wavelet'), findsOneWidget);
    expect(find.byKey(const ValueKey('source-playing')), findsOneWidget);
    expect(find.textContaining('Kestrel · Official audio'), findsOneWidget);
    expect(find.textContaining('Official audio · 4:12'), findsNothing); // the length is in its own column
    expect(find.byKey(const ValueKey('source-length')), findsNWidgets(4));
    expect(find.text('4:12'), findsWidgets);
    expect(find.text('Your choice'), findsOneWidget);
    expect(find.textContaining('Openreel'), findsOneWidget); // empty label: the source's name
    // The playing version comes first.
    expect(t.getTopLeft(find.textContaining('Kestrel')).dy, lessThan(t.getTopLeft(find.textContaining('Wavelet')).dy));
    expect(find.textContaining('Northdisc'), findsOneWidget);
    expect(find.textContaining('slow'), findsOneWidget);
    expect(find.textContaining('source down'), findsOneWidget);
    await t.tap(find.textContaining('Kestrel'));
    await t.pump();
    await t.tap(find.textContaining('Wavelet'));
    expect(f.calls, ['pick kestrel r-kestrel', 'clearPick']);
  });

  semTest('the uploads of another song can be chosen from too', (t) async {
    useMockupView(t);
    final f = FakeBackend()..cands = candidateFixtures();
    var picked = 0;
    final other = mkTrack('other', 'Ukufa', 'uMgqashiyo Ndlovu', 'mist', 290000);
    await t.pumpWidget(app(
      Builder(
        builder: (c) => TextButton(
          onPressed: () => showSereneSheet<void>(c, builder: (_) => SourceSheet(track: other, title: 'Which one is it?', onPicked: () => picked++)),
          child: const Text('open'),
        ),
      ),
      f,
      playing(),
    ));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Which one is it?'), findsOneWidget);
    expect(find.textContaining('Ukufa'), findsOneWidget);
    await t.tap(find.textContaining('Kestrel'));
    await t.pumpAndSettle();
    expect(f.calls, ['pick kestrel r-kestrel']);
    expect(picked, 1);
    expect(find.text('Which one is it?'), findsNothing);
  });

  semTest('calm mode shows the lyric line and offers to leave', (t) async {
    useMockupView(t);
    final f = FakeBackend()..lyricsResult = calmLyrics();
    await t.pumpWidget(app(const CalmModePage(animate: false), f, nowPlayingSnap(positionSec: 30), scaffold: false));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Let the water find its way'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Tap to leave')), findsWidgets);
  });

  semTest('car mode shows big controls, error and shortcuts', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const CarModePage(), f, playing(error: 'tcp: ffurl_read returned 0xffffff92')));
    await t.pump();
    await t.pump();
    expect(find.text('Exit'), findsOneWidget);
    expect(find.text('Connection dropped, retrying…'), findsOneWidget);
    expect(find.textContaining('ffurl'), findsNothing);
    expect(find.text('Drift Line'), findsOneWidget);
    await t.tap(sem('Previous').first);
    await t.tap(sem('Pause').first);
    await t.tap(sem('Next').first);
    await t.tap(find.text('Recent'));
    await t.tap(find.text('Liked'));
    await t.tap(find.text('Daily mix'));
    await t.pump();
    expect(f.calls, containsAll(['previous', 'playPause', 'next', 'playRecent', 'playLiked', 'playDailyMix']));
  });
  semTest('dragging round the Now Playing ring seeks', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await openPage(t, f, playing());
    final box = t.getRect(find.byType(RingSeek));
    final c = box.center;
    final r = box.width * 412 / 844;
    // 12 o'clock to 3 o'clock along the ring, then let go.
    final g = await t.startGesture(Offset(c.dx, c.dy - r));
    for (var i = 1; i <= 10; i++) {
      final a = (math.pi / 2) * i / 10;
      await g.moveTo(Offset(c.dx + r * math.sin(a), c.dy - r * math.cos(a)));
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await t.pump(const Duration(milliseconds: 100));
    final seeks = f.calls.where((c) => c.startsWith('seek ')).toList();
    expect(seeks, hasLength(1), reason: f.calls.toString());
    final ms = int.parse(seeks.single.substring(5));
    expect(ms, closeTo(63000, 4000)); // 25 % of 4:12
    await t.pump(const Duration(seconds: 3));
  });

  semTest('lyrics view scrolls freely by finger, then returns to the current line', (t) async {
    useMockupView(t);
    final f = FakeBackend()..lyricsResult = firstLightLyrics();
    await openPage(t, f, lyricsSnap(positionSec: lyricsScreenPositionSec), page: const NowPlayingPage(showLyrics: true));
    await t.pump(const Duration(milliseconds: 800));
    final line = find.text("I don't need to know");
    expect(line, findsOneWidget);
    final home = t.getTopLeft(line).dy;

    // Drag up by hand, with a pause so there is no fling.
    final g = await t.startGesture(t.getCenter(line));
    for (var i = 0; i < 10; i++) {
      await g.moveBy(const Offset(0, -30));
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pump(const Duration(milliseconds: 300));
    await g.up();
    await t.pump(const Duration(milliseconds: 100));
    expect(t.getTopLeft(line).dy, lessThan(home - 100), reason: 'lines moved up with the finger');

    await t.pump(const Duration(seconds: 1));
    expect(t.getTopLeft(line).dy, lessThan(home - 100), reason: 'and stay there');

    await t.pump(const Duration(milliseconds: 2500));
    await t.pump(const Duration(seconds: 1));
    await t.pump(const Duration(milliseconds: 500));
    expect(t.getTopLeft(line).dy, closeTo(home, 5), reason: 'back at the current line');

    await t.tap(find.text('Where the quiet roads will go'));
    expect(f.calls, contains('seek 46000'));
  });

  semTest('mini player: drag from the cover seeks, drag elsewhere skips', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(app(const PlayingMiniPlayer(), f, playing()));
    await t.pump();
    final r = t.getRect(find.byType(MiniPlayer));

    final g = await t.startGesture(Offset(r.left + r.height * 0.4, r.center.dy));
    // Small first steps, like a finger: the drag is judged where it starts.
    for (var i = 0; i < 6; i++) {
      await g.moveBy(const Offset(4, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 8; i++) {
      await g.moveBy(const Offset(40, 0));
      await t.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await t.pump();
    expect(f.calls.where((c) => c.startsWith('seek ')), hasLength(1), reason: f.calls.toString());
    expect(f.calls, isNot(contains('next')));
    expect(f.calls, isNot(contains('previous')));
    await t.pump(const Duration(seconds: 3)); // the held-position timer

    f.calls.clear();
    final mid = Offset(r.center.dx, r.center.dy);
    await t.flingFrom(mid, const Offset(-300, 0), 1000);
    await t.pump();
    await t.flingFrom(mid, const Offset(300, 0), 1000);
    await t.pump();
    expect(f.calls, ['next', 'previous']);
  });

  // The phone showed yellow-underlined text: the real routes had no Material.
  testWidgets('Now Playing and Calm opened through their routes have no debug text style', (t) async {
    useMockupView(t);
    final f = FakeBackend();
    await t.pumpWidget(ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        playerSnapshotProvider.overrideWith((ref) => Stream.value(nowPlayingSnap())),
      ],
      child: MaterialApp(
        theme: sereneTheme(),
        home: Builder(builder: (c) => GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => openNowPlaying(c), child: const SizedBox.expand())),
      ),
    ));
    await t.tap(find.byType(GestureDetector).first);
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    TextDecoration? deco(String text) => DefaultTextStyle.of(t.element(find.text(text).first)).style.decoration;
    expect(deco('Drift Line'), isNot(TextDecoration.underline));
    await t.tap(find.text('Calm'));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(find.byType(CalmModePage), findsOneWidget);
    expect(DefaultTextStyle.of(t.element(find.byType(CalmModePage))).style.decoration, isNot(TextDecoration.underline));
  });
}

/// A widget test with the semantics tree on (so label finders work).
void semTest(String name, Future<void> Function(WidgetTester) body, {bool skip = false}) {
  testWidgets(name, skip: skip, (t) async {
    final h = t.ensureSemantics();
    try {
      await body(t);
    } finally {
      h.dispose();
    }
  });
}
