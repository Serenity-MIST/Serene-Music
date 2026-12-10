import 'dart:async';

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/state/library_changes_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/bookmarks.dart';
import 'package:serene_music/ui/mobile/playing/lyrics_words.dart';
import 'package:serene_music/ui/mobile/playing/menu_sheet.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart';

import 'fixtures.dart';

class FakeBookmarks implements BookmarksBackend {
  FakeBookmarks([List<Bookmark>? start]) : items = [...?start];
  final List<Bookmark> items;
  final added = <(Duration, String?)>[];
  final removed = <String>[];

  @override
  Future<List<Bookmark>> list(String trackId) async => [...items];
  @override
  Future<void> add(String trackId, Duration position, {String? label}) async {
    added.add((position, label));
    items.add(Bookmark(id: 'b${items.length}', trackId: trackId, positionMs: BigInt.from(position.inMilliseconds), label: label, createdAt: 0));
  }

  @override
  Future<void> remove(String id) async {
    removed.add(id);
    items.removeWhere((b) => b.id == id);
  }
}

Bookmark bm(String id, int ms, [String? label]) => Bookmark(id: id, trackId: 't-long-mix', positionMs: BigInt.from(ms), label: label, createdAt: 0);

final longMix = mkTrack('t-long-mix', 'Long Mix', 'Mara Ellis', 'lowTide', 11 * 60 * 1000);

PlayerSnapshot longSnap() => PlayerSnapshot(
      track: longMix,
      queue: qstate(),
      position: const Duration(minutes: 3, seconds: 5),
      duration: const Duration(minutes: 11),
      playing: true,
    );

Widget appWith(Widget child, FakeBackend f, PlayerSnapshot snap, List<Override> extra, {bool scaffold = false, Stream<LibraryChange>? changes}) => ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        sleepClockProvider.overrideWithValue(() => sleepFixtureNow),
        playerSnapshotProvider.overrideWith((ref) => Stream.value(snap)),
        libraryChangesProvider.overrideWith((ref) => changes ?? const Stream.empty()),
        ...extra,
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sereneTheme(),
        home: scaffold ? Scaffold(body: child) : Material(type: MaterialType.transparency, child: child),
      ),
    );

Future<void> settle(WidgetTester t) async {
  await t.pump();
  for (var i = 0; i < 6; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  setUpAll(loadInter);

  group('word by word (#38)', () {
    final words = [
      const LyricLineWords(startMs: 34000, text: "I don't need to know", words: [
        LyricWord(startMs: 34000, text: 'I'),
        LyricWord(startMs: 36000, text: "don't"),
        LyricWord(startMs: 38000, text: 'need'),
        LyricWord(startMs: 40000, text: 'to'),
        LyricWord(startMs: 42000, text: 'know'),
      ]),
    ];

    Future<void> open(WidgetTester t, List<LyricLineWords> w, {int offset = 0}) async {
      useMockupView(t);
      final f = FakeBackend()
        ..lyricsResult = firstLightLyrics()
        ..settings['lyrics_offsets'] = '{"t-light":$offset}';
      await t.pumpWidget(appWith(const NowPlayingPage(showLyrics: true), f, lyricsSnap(positionSec: 40), [
        lyricWordsLoaderProvider.overrideWithValue((_) async => w),
      ]));
      await settle(t);
    }

    RichText line(WidgetTester t) =>
        t.widgetList<RichText>(find.byType(RichText)).firstWhere((r) => r.text.toPlainText() == "I don't need to know");

    List<Color?> colours(RichText r) {
      var root = r.text as TextSpan;
      if (root.children!.length == 1 && (root.children!.single as TextSpan).children != null) root = root.children!.single as TextSpan;
      return [for (final s in root.children!) (s as TextSpan).style?.color];
    }

    testWidgets('the current line fills word by word', (t) async {
      await open(t, words);
      expect(colours(line(t)), [SereneColors.amber, SereneColors.amber, SereneColors.amber, SereneColors.amber, SereneColors.ink52]);
    });

    testWidgets('the song offset moves the fill', (t) async {
      await open(t, words, offset: -3000); // 37 s: two words sung
      expect(colours(line(t)).where((c) => c == SereneColors.amber), hasLength(2));
    });

    testWidgets('without word timings the line stays whole', (t) async {
      await open(t, const []);
      expect(find.text("I don't need to know"), findsOneWidget);
    });
  });

  group('bookmarks (#34)', () {
    Future<void> openMenu(WidgetTester t, PlayerSnapshot snap, FakeBookmarks b) async {
      useMockupView(t);
      await t.pumpWidget(appWith(
        Consumer(builder: (c, ref, _) => TextButton(onPressed: () => showPlayingMenu(c, ref), child: const Text('open'))),
        FakeBackend(),
        snap,
        [bookmarksBackendProvider.overrideWithValue(b)],
        scaffold: true,
      ));
      await t.pump();
      await t.tap(find.text('open'));
      await settle(t);
    }

    testWidgets('a short song with no bookmarks does not offer them', (t) async {
      await openMenu(t, nowPlayingSnap(), FakeBookmarks());
      expect(find.text('Bookmark'), findsNothing);
    });

    testWidgets('a long song offers Bookmark and saves the position', (t) async {
      final b = FakeBookmarks();
      await openMenu(t, longSnap(), b);
      await t.ensureVisible(find.text('Bookmark'));
      await t.tap(find.text('Bookmark'));
      await settle(t);
      expect(b.added, [(const Duration(minutes: 3, seconds: 5), null)]);
      expect(find.textContaining('Bookmarked at 3:05'), findsOneWidget);
    });

    testWidgets('a short song that already has bookmarks offers them', (t) async {
      final b = FakeBookmarks([bm('x', 60000, 'chorus')]);
      await openMenu(t, nowPlayingSnap(), b);
      expect(find.text('Bookmark'), findsOneWidget);
      expect(find.text('Bookmarks'), findsOneWidget);
    });

    testWidgets('the list jumps, adds with a note and removes', (t) async {
      useMockupView(t);
      final b = FakeBookmarks([bm('a', 90000, 'chorus'), bm('b', 400000)]);
      final f = FakeBackend();
      await t.pumpWidget(appWith(
        Consumer(builder: (c, ref, _) => TextButton(onPressed: () => showBookmarks(c, longMix), child: const Text('open'))),
        f,
        longSnap(),
        [bookmarksBackendProvider.overrideWithValue(b)],
        scaffold: true,
      ));
      await t.pump();
      await t.tap(find.text('open'));
      await settle(t);
      expect(find.text('1:30'), findsOneWidget);
      expect(find.text('chorus'), findsOneWidget);
      expect(find.text('6:40'), findsOneWidget);
      // The remove button looks small but keeps a 48 dp tap area.
      final rm = find.descendant(of: find.byKey(const ValueKey('bookmark-a')), matching: find.byType(SerenePressable)).last;
      expect(t.getSize(rm).shortestSide, greaterThanOrEqualTo(SereneFit.minTapOf(t.element(rm)) - 0.01));

      await t.enterText(find.byType(TextField), 'the bridge');
      await t.tap(find.text('Add here'));
      await settle(t);
      expect(b.added, [(const Duration(minutes: 3, seconds: 5), 'the bridge')]);
      expect(find.text('the bridge'), findsOneWidget);

      await t.tap(find.descendant(of: find.byKey(const ValueKey('bookmark-a')), matching: find.byType(SerenePressable)).last);
      await settle(t);
      expect(b.removed, ['a']);
      expect(find.text('1:30'), findsNothing);

      await t.tap(find.text('6:40'));
      await settle(t);
      expect(f.calls, contains('seek 400000'));
    });
  });

  group('sleep chip (#49)', () {
    Future<void> open(WidgetTester t, PlayerSnapshot snap, FakeBackend f) async {
      useMockupView(t);
      await t.pumpWidget(appWith(const NowPlayingPage(), f, snap, []));
      await settle(t);
    }

    testWidgets('no chip without a timer', (t) async {
      await open(t, nowPlayingSnap(), FakeBackend());
      expect(find.byKey(const ValueKey('sleep-chip-text')), findsNothing);
    });

    testWidgets('minutes: shows the time left, opens the sheet, long-press adds five', (t) async {
      final f = FakeBackend();
      await open(t, nowPlayingSnap(sleep: const Duration(minutes: 23, seconds: 41)), f);
      final chipText = find.byKey(const ValueKey('sleep-chip-text'));
      expect(['23:41', '23:40'], contains(t.widget<SereneFitLabel>(chipText).text)); // counts down once a second
      // Five chips fit in a row, in order, inside the screen.
      final r = [t.getRect(find.text('Lyrics')), t.getRect(find.text('Calm')), t.getRect(chipText), t.getRect(find.text('Queue'))];
      for (var i = 1; i < r.length; i++) {
        expect(r[i].left, greaterThan(r[i - 1].right));
      }
      expect(r.first.left, greaterThanOrEqualTo(0));
      expect(r.last.right, lessThanOrEqualTo(400));
      await t.longPress(chipText);
      await t.pump();
      expect(f.calls, contains('sleep 29'));
      await t.tap(chipText);
      await settle(t);
      expect(find.byType(SleepSheet), findsOneWidget);
    });

    testWidgets('end of song', (t) async {
      await open(t, nowPlayingSnap(sleepEnd: true), FakeBackend());
      expect(find.text('End of song'), findsOneWidget);
    });

    testWidgets('songs mode', (t) async {
      await open(t, nowPlayingSnap(), FakeBackend());
      ProviderScope.containerOf(t.element(find.byType(NowPlayingPage))).read(sleepSongsProvider.notifier).start(3);
      await settle(t);
      expect(find.text('3 songs'), findsOneWidget);
    });
  });

  testWidgets('the heart follows a like from elsewhere (#4)', (t) async {
    useMockupView(t);
    final h = t.ensureSemantics();
    final changes = StreamController<LibraryChange>();
    addTearDown(changes.close);
    final f = FakeBackend();
    await t.pumpWidget(appWith(const NowPlayingPage(), f, nowPlayingSnap(), const [], changes: changes.stream));
    await settle(t);
    expect(find.bySemanticsLabel(RegExp('^Like')), findsWidgets);
    f.liked = true;
    changes.add(LibraryChange(kind: LibraryChangeKind.likes, trackId: 't-drift', tables: [], seq: BigInt.from(1)));
    await settle(t);
    expect(find.bySemanticsLabel(RegExp('^Unlike')), findsWidgets);
    h.dispose();
  });
}
