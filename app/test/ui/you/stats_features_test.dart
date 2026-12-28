import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/history_page.dart';
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/recap_page.dart';
import 'package:serene_music/ui/mobile/you/stats_motion.dart';
import 'package:serene_music/ui/mobile/you/stats_page.dart';
import 'package:serene_music/ui/mobile/you/stats_widgets.dart' show StatRow;
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart';

import 'fakes.dart';

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
  await t.pump(const Duration(milliseconds: 400));
  await t.pump(const Duration(milliseconds: 400));
}

api.TopArtist _artist(int rank, String id, String name) => api.TopArtist(rank: rank, artist: api.Artist(id: id, name: name, genres: const []), plays: 50 - rank, time: dur('3 h'));

Widget _app(Widget page, FakeBackend b, {DateTimeRange? picks, FakePrivate? priv, Future<List<api.Track>> Function(String)? genre}) => ProviderScope(
  overrides: [
    if (genre != null) genreSongsProvider.overrideWithValue(genre),
    youBackendProvider.overrideWithValue(b),
    ...testStateOverrides,
    dateRangePickerProvider.overrideWithValue((context, current) async => picks),
    audioSettingsProvider.overrideWith(FakeAudio.new),
    privateSessionProvider.overrideWith(() => priv ?? FakePrivate()),
  ],
  child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: page)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(1080, 4200);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.reset);
  }

  /// To the end of the page.
  Future<void> down(WidgetTester t) async {
    final page = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;
    await t.drag(page, const Offset(0, -3000));
    await settle(t);
  }

  final plays = [
    const PlayEntry(id: 'p1', title: 'Low Tide', subtitle: 'Moon Harbour', playedAtMs: 0),
    const PlayEntry(id: 'p2', title: 'Paper Boats', subtitle: 'Moon Harbour', playedAtMs: 0),
  ];

  group('Listening history (#55)', () {
    testWidgets('lists plays, and a swipe asks first, then removes just that play', (t) async {
      tall(t);
      final b = FakeBackend()..plays = [...plays];
      await t.pumpWidget(_app(const HistoryPage(), b));
      await settle(t);
      expect(find.text('Low Tide'), findsOneWidget);
      await t.drag(find.text('Low Tide'), const Offset(-600, 0));
      await settle(t);
      expect(find.text('Remove from history'), findsNWidgets(2));
      expect(b.calls, isNot(contains('deletePlay:p1')));
      await t.tap(find.text('Remove from history').last);
      await settle(t);
      expect(b.calls, contains('deletePlay:p1'));
      expect(find.text('Low Tide'), findsNothing);
      expect(find.text('Paper Boats'), findsOneWidget);
    });

    testWidgets('keeping it removes nothing; long-press also asks', (t) async {
      tall(t);
      final b = FakeBackend()..plays = [...plays];
      await t.pumpWidget(_app(const HistoryPage(), b));
      await settle(t);
      await t.longPress(find.text('Paper Boats'));
      await settle(t);
      expect(find.text('Remove from history'), findsNWidgets(2));
      await t.tap(find.text('Keep it'));
      await settle(t);
      expect(b.calls.where((c) => c.startsWith('deletePlay')), isEmpty);
      expect(find.text('Paper Boats'), findsOneWidget);
    });

    testWidgets('the confirm says it will not count in stats or mixes, and a removed row folds away', (t) async {
      tall(t);
      final b = FakeBackend()..plays = [...plays];
      await t.pumpWidget(_app(const HistoryPage(), b));
      await settle(t);
      await t.longPress(find.text('Low Tide'));
      await settle(t);
      expect(find.textContaining('It won\'t count in your stats or mixes.'), findsOneWidget);
      expect(find.text('Remove from history'), findsNWidgets(2));
      await t.tap(find.text('Remove from history').last);
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(b.calls, contains('deletePlay:p1'));
      expect(find.text('Low Tide'), findsOneWidget, reason: 'still folding');
      await settle(t);
      expect(find.text('Low Tide'), findsNothing);
    });

    testWidgets('rows show the artist and how long it was played, and the next page loads near the end', (t) async {
      tall(t);
      final many = [
        for (var i = 0; i < 45; i++) PlayEntry(id: 'x$i', title: 'Song $i', subtitle: 'Artist', playedAtMs: 1000000 - i, secondsHeard: i == 0 ? 187 : 60),
      ];
      final b = FakeBackend()..plays = many;
      await t.pumpWidget(_app(const HistoryPage(), b));
      await settle(t);
      expect(find.textContaining('played 3:07 · '), findsOneWidget);
      expect(b.calls.where((c) => c.startsWith('recentPlays')), ['recentPlays:first']);
      await t.drag(find.byType(ListView).first, const Offset(0, -6000));
      await settle(t);
      await t.pump(const Duration(milliseconds: 500));
      expect(b.calls, contains('recentPlays:${1000000 - 29}'));
      await t.drag(find.byType(ListView).first, const Offset(0, -6000));
      await settle(t);
      expect(find.text('Song 44'), findsOneWidget);
    });

    testWidgets('Pause history is the private session switch', (t) async {
      tall(t);
      final priv = FakePrivate();
      await t.pumpWidget(_app(const HistoryPage(), FakeBackend()..plays = [...plays], priv: priv));
      await settle(t);
      expect(find.text('Pause history'), findsOneWidget);
      await t.tap(find.text('Pause history'));
      await settle(t);
      expect(priv.state.value, isTrue);
    });

    testWidgets('with no core delete the rows are read-only and say so; empty shows the empty state', (t) async {
      tall(t);
      final b = FakeBackend()
        ..plays = [...plays]
        ..deletable = false;
      await t.pumpWidget(_app(const HistoryPage(), b));
      await settle(t);
      expect(find.byType(Dismissible), findsNothing);
      expect(find.textContaining('not available'), findsOneWidget);
      final e = FakeBackend()..plays = [];
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(_app(const HistoryPage(), e));
      await settle(t);
      expect(find.byType(SereneEmptyState), findsOneWidget);
    });
  });

  group('Recap cards (#56 #57 #58)', () {
    final artists = [_artist(1, 'a1', 'Moon Harbour'), _artist(2, 'a2', 'Pale Fire'), _artist(3, 'a3', 'Glass Orchard'), _artist(4, 'a4', 'Tin Bell')];
    api.TopTrack song(int rank, int year) => api.TopTrack(
      rank: rank,
      plays: 50 - rank,
      time: dur('1 h'),
      track: api.Track(id: 's$rank', title: 'Song $rank', artists: const [], artistDisplay: 'Someone', releaseDate: '$year', genres: const [], credits: const [], isLocal: false),
    );
    // The story is tapped through: the right side is next.
    Future<void> next(WidgetTester t) async {
      await t.tapAt(const Offset(420, 800));
      await settle(t);
    }

    testWidgets('guess first: the right pick says Yes!', (t) async {
      tall(t);
      final b = FakeBackend()..artists = artists;
      await t.pumpWidget(_app(const RecapPage(), b));
      await settle(t);
      await next(t);
      expect(find.text('Guess first'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w.key.toString().contains("'guess:")), findsNWidgets(3));
      expect(find.byKey(const Key('guess:a1')), findsOneWidget, reason: 'the real top artist is always one of the three');
      await t.tap(find.byKey(const Key('guess:a1')));
      await settle(t);
      expect(find.text('Guess first'), findsOneWidget, reason: 'a guess is not a tap on next');
      expect(t.widget<Text>(find.byKey(const Key('guessResult'))).data, 'Yes!');
    });

    testWidgets('guess first: a wrong pick says who it was', (t) async {
      tall(t);
      final b = FakeBackend()..artists = artists;
      await t.pumpWidget(_app(const RecapPage(), b));
      await settle(t);
      await next(t);
      final wrong = ['a2', 'a3', 'a4'].firstWhere((id) => find.byKey(Key('guess:$id')).evaluate().isNotEmpty);
      await t.tap(find.byKey(Key('guess:$wrong')));
      await settle(t);
      expect(t.widget<Text>(find.byKey(const Key('guessResult'))).data, 'It was Moon Harbour');
    });

    testWidgets('the guess is skipped with fewer than three artists', (t) async {
      tall(t);
      final b = FakeBackend()..artists = artists.take(2).toList();
      await t.pumpWidget(_app(const RecapPage(), b));
      await settle(t);
      expect(find.byKey(const Key('recapTotal')), findsOneWidget);
      await next(t);
      expect(find.text('Guess first'), findsNothing);
      expect(find.text('Your top artist'), findsOneWidget);
    });

    testWidgets('the guess can be turned off', (t) async {
      tall(t);
      final b = FakeBackend()..artists = artists;
      await t.pumpWidget(_app(const RecapPage(guessFirst: false), b));
      await settle(t);
      await next(t);
      expect(find.text('Guess first'), findsNothing);
    });

    testWidgets('listening age and genres explored come from the year\'s songs and genres', (t) async {
      tall(t);
      final b = FakeBackend()
        ..yearTracks = [song(1, 1994), song(2, 1996), song(3, 1997), song(4, 1992), song(5, 1981)]
        ..yearGenres = [for (var i = 0; i < 14; i++) api.TopGenre(rank: i + 1, name: 'Genre $i', plays: 14 - i, time: dur('1 h'))];
      await t.pumpWidget(_app(const RecapPage(), b));
      await settle(t);
      // opening, song, top 5, genre, age, genres explored, summary
      for (var i = 0; i < 4; i++) {
        await next(t);
      }
      expect(t.widget<Text>(find.descendant(of: find.byKey(const Key('ageDecade')), matching: find.byType(Text))).data, '1990s');
      expect(find.textContaining('A typical song was from 1994'), findsOneWidget);
      await next(t);
      expect(t.widget<Text>(find.descendant(of: find.byKey(const Key('genresCount')), matching: find.byType(Text))).data, '14');
    });

    testWidgets('fewer than five songs with a year means no listening age card', (t) async {
      tall(t);
      final b = FakeBackend()..yearTracks = [song(1, 1994), song(2, 1996)];
      await t.pumpWidget(_app(const RecapPage(), b));
      await settle(t);
      for (var i = 0; i < 6; i++) {
        await next(t);
        expect(find.byKey(const Key('ageDecade')), findsNothing);
      }
    });
  });

  group('Stats (#59 and motion)', () {
    testWidgets('Custom opens the picker and asks the core for that range', (t) async {
      tall(t);
      final b = FakeBackend();
      final range = DateTimeRange(start: DateTime(2026, 11, 12), end: DateTime(2026, 12, 8));
      await t.pumpWidget(_app(const StatsPage(), b, picks: range));
      await settle(t);
      await t.tap(find.text('Pick dates'));
      await settle(t);
      expect(b.lastPeriod!.kind, api.StatsPeriodKind.custom);
      expect(b.lastPeriod!.from!.toInt(), DateTime(2026, 11, 12).millisecondsSinceEpoch);
      expect(b.lastPeriod!.to!.toInt(), DateTime(2026, 12, 9).millisecondsSinceEpoch - 1);
      expect(find.byKey(const Key('rangeChip')), findsOneWidget);
      expect(find.text('12 Nov - 8 Dec'), findsWidgets);
    });

    testWidgets('a genre plays its songs, and says so when it has none', (t) async {
      tall(t);
      final asked = <String>[];
      await t.pumpWidget(_app(const StatsPage(), FakeBackend(), genre: (name) async {
        asked.add(name);
        return const [];
      }));
      await settle(t);
      await down(t);
      await t.drag(find.text('Albums'), const Offset(-300, 0));
      await settle(t);
      await t.tap(find.text('Genres'));
      await settle(t);
      await t.tap(find.text('Ambient folk'));
      await settle(t);
      expect(asked, ['Ambient folk']);
      expect(find.text('No songs to play from Ambient folk yet.'), findsOneWidget);
      await t.pump(const Duration(seconds: 6));
    });

    testWidgets('an artist opens their page', (t) async {
      tall(t);
      await t.pumpWidget(_app(const StatsPage(), FakeBackend()..artists = [_artist(1, 'a1', 'Moon Harbour')]));
      await settle(t);
      await down(t);
      await t.tap(find.text('Artists'));
      await settle(t);
      final row = find.byType(StatRow).first;
      expect(t.widget<StatRow>(row).onTap, isNotNull);
      expect(t.getSemantics(row).flagsCollection.isButton, isTrue);
    });

    testWidgets('cancelling the picker keeps the current period', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(_app(const StatsPage(), b));
      await settle(t);
      await t.tap(find.text('Pick dates'));
      await settle(t);
      expect(b.lastStatsKind, api.StatsPeriodKind.thisWeek);
      expect(find.byKey(const Key('rangeChip')), findsNothing);
    });

    test('weekdayMinutes adds each day to its weekday', () {
      // 2026-12-07 is a Monday, 2026-12-13 a Sunday.
      final days = [
        const DayStat(day: '2026-12-07', plays: 1, seconds: 600),
        const DayStat(day: '2026-12-14', plays: 1, seconds: 1200),
        const DayStat(day: '2026-12-13', plays: 2, seconds: 120),
      ];
      expect(weekdayMinutes(days), [30, 0, 0, 0, 0, 0, 2]);
    });

    testWidgets('the weekday bars come from the days the core reports, for the chosen period', (t) async {
      tall(t);
      final b = FakeBackend()..dayStats = [const DayStat(day: '2026-12-09', plays: 3, seconds: 3600)]; // a Wednesday
      await t.pumpWidget(_app(const StatsPage(), b));
      await settle(t);
      expect(t.getSize(find.byKey(const Key('bar2'))).height, greaterThan(dp(100)));
      expect(t.getSize(find.byKey(const Key('bar0'))).height, dp(8));
      final week = b.lastDayRange!;
      expect(DateTime.fromMillisecondsSinceEpoch(week.$2).difference(DateTime.fromMillisecondsSinceEpoch(week.$1)).inHours, inInclusiveRange(166, 170));
      expect(DateTime.fromMillisecondsSinceEpoch(week.$1).weekday, DateTime.monday);
    });

    testWidgets('Custom asks for the days of the picked range', (t) async {
      tall(t);
      final b = FakeBackend();
      final range = DateTimeRange(start: DateTime(2026, 11, 12), end: DateTime(2026, 12, 8));
      await t.pumpWidget(_app(const StatsPage(), b, picks: range));
      await settle(t);
      await t.tap(find.text('Pick dates'));
      await settle(t);
      expect(b.lastDayRange, (DateTime(2026, 11, 12).millisecondsSinceEpoch, DateTime(2026, 12, 9).millisecondsSinceEpoch));
    });

    testWidgets('the bars grow on first show, and a finger on a bar reads its time', (t) async {
      tall(t);
      await t.pumpWidget(_app(const StatsPage(), FakeBackend()));
      await t.pump();
      await t.pump(const Duration(milliseconds: 50));
      await settle(t);
      final bar = find.byKey(const Key('bar0'));
      expect(bar, findsOneWidget);
      expect(t.getSize(bar).height, greaterThan(dp(8)));
      final box = find.byKey(const Key('weekdayBars'));
      final g = await t.startGesture(t.getTopLeft(box) + const Offset(10, 40));
      await t.pump(const Duration(milliseconds: 200));
      expect(t.widget<Text>(find.byKey(const Key('barReadout'))).data, startsWith('Monday · '));
      await g.moveBy(Offset(t.getSize(box).width * 0.9, 0));
      await t.pump(const Duration(milliseconds: 50));
      expect(t.widget<Text>(find.byKey(const Key('barReadout'))).data, startsWith('Sunday · '));
      await g.up();
      await t.pump(const Duration(milliseconds: 200));
      expect(t.widget<Text>(find.byKey(const Key('barReadout'))).data, startsWith('Busiest day: '));
      expect(find.byKey(const Key('todayBarLabel')), findsOneWidget);
    });

    testWidgets('All shows all-time stats, and the all-time Wrapped opens', (t) async {
      tall(t);
      final b = FakeBackend();
      await t.pumpWidget(_app(const StatsPage(), b));
      await settle(t);
      await t.tap(find.text('All'));
      await settle(t);
      expect(b.lastStatsKind, api.StatsPeriodKind.allTime);
      expect(find.text('All time'), findsOneWidget);
      await t.ensureVisible(find.byKey(const Key('allTimeWrappedRow')));
      await settle(t);
      await t.tap(find.byKey(const Key('allTimeWrappedRow')));
      await settle(t);
      expect(find.byType(RecapPage), findsOneWidget);
    });

    testWidgets('the total counts up once on first show, then reads the core text', (t) async {
      tall(t);
      await t.pumpWidget(_app(const StatsPage(), FakeBackend()));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 60));
      final early = t.widget<Text>(find.descendant(of: find.byKey(const Key('statsTotal')), matching: find.byType(Text))).data;
      expect(early, isNot('14 h 32 min'));
      await settle(t);
      expect(t.widget<Text>(find.descendant(of: find.byKey(const Key('statsTotal')), matching: find.byType(Text))).data, '14 h 32 min');
    });

    testWidgets('with remove animations on, numbers and bars are there at once', (t) async {
      tall(t);
      t.platformDispatcher.accessibilityFeaturesTestValue = FakeAccessibilityFeatures.allOn;
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await t.pumpWidget(_app(const StatsPage(), FakeBackend()));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(t.widget<Text>(find.descendant(of: find.byKey(const Key('statsTotal')), matching: find.byType(Text))).data, '14 h 32 min');
    });
  });

  group('Profile (#60)', () {
    testWidgets('My activity opens this month\'s top artists', (t) async {
      tall(t);
      final b = FakeBackend()..artists = [_artist(1, 'a1', 'Moon Harbour'), _artist(2, 'a2', 'Pale Fire')];
      await t.pumpWidget(_app(const ProfilePage(), b));
      await settle(t);
      expect(find.text('My activity'), findsOneWidget);
      await t.tap(find.byKey(const Key('activityRow')));
      await t.pumpAndSettle(const Duration(milliseconds: 100));
      expect(find.text('Top artists this month'), findsOneWidget);
      expect(find.text('Moon Harbour'), findsOneWidget);
      expect(b.lastStatsKind, api.StatsPeriodKind.thisMonth);
    });
  });
}

