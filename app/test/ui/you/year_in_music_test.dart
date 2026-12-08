// "Your year in music": the story's taps, hold, timing, audio calls, share buttons and the data functions.
import 'dart:ui' show AccessibilityFeatures;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/ui/mobile/you/recap_audio.dart';
import 'package:serene_music/ui/mobile/you/you_backend.dart';
import 'package:serene_music/ui/mobile/you/recap_page.dart';
import 'package:serene_music/ui/mobile/you/year_in_music_data.dart';

import 'fakes.dart';
import 'render360.dart';

class RecordingAudio implements RecapAudio {
  final events = <String>[];
  @override
  Future<void> enter() async => events.add('enter');
  @override
  Future<void> playClip(api.Track? track) async => events.add('clip:${track?.id ?? 'none'}');
  @override
  Future<void> hold() async => events.add('hold');
  @override
  Future<void> release() async => events.add('release');
  @override
  Future<void> leave() async => events.add('leave');
}

api.Track tk(String id, String artistId, int? year, List<String> genres) => api.Track(
  id: id,
  title: 'Song $id',
  artists: [api.ArtistCredit(artistId: artistId, name: 'Artist $artistId', featured: false)],
  artistDisplay: 'Artist $artistId',
  releaseDate: year == null ? null : '$year-05-01',
  genres: genres,
  credits: const [],
  isLocal: false,
);

api.TopTrack top(int rank, api.Track t, int plays) => api.TopTrack(rank: rank, track: t, plays: plays, time: dur('1 h'));

api.TopArtist artist(int rank, String id) => api.TopArtist(rank: rank, artist: api.Artist(id: id, name: 'Artist $id', genres: const []), plays: 250 - rank * 20, time: dur('9 h'));

/// Songs: t1 1994, t2 1996, t3 1999, t4 2004, t5 2011, t6 1991.
final yearSongs = [
  top(1, tk('t1', 'a1', 1994, ['Ambient folk']), 96),
  top(2, tk('t2', 'a2', 1996, ['Dream pop']), 80),
  top(3, tk('t3', 'a3', 1999, ['Dream pop', 'Ambient folk']), 70),
  top(4, tk('t4', 'a1', 2004, ['Shoegaze']), 60),
  top(5, tk('t5', 'a4', 2011, const []), 50),
  top(6, tk('t6', 'a2', 1991, ['Ambient folk']), 40),
];

/// Numbers that agree: 70 h = Phone 50 h + PC 20 h, 1000 plays; the songs, artists and
/// genres below all add up to less than that.
class YearBackend extends FakeBackend {
  YearBackend() {
    artists = [artist(1, 'a1'), artist(2, 'a2'), artist(3, 'a3'), artist(4, 'a4')];
    yearTracks = yearSongs;
    yearGenres = [
      api.TopGenre(rank: 1, name: 'Ambient folk', plays: 300, time: dur('20 h')),
      api.TopGenre(rank: 2, name: 'Dream pop', plays: 200, time: dur('14 h')),
      api.TopGenre(rank: 3, name: 'Shoegaze', plays: 100, time: dur('7 h')),
    ];
  }
  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async {
    lastPeriod = p;
    return yearSummaryFixture(
      p,
      total: dur('70 h', 252000000),
      plays: 1000,
      perDevice: [
        api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: dur('50 h', 180000000)),
        api.DeviceTotal(deviceId: 'd2', deviceName: 'PC', time: dur('20 h', 72000000)),
      ],
      artists: artists,
    );
  }
}

YearBackend yearBackend() => YearBackend();

/// Two phones and no PC: counted as one, so no split shows. 3 h 31 min = 2 h 38 min + 53 min.
class TwoPhones extends FakeBackend {
  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async => yearSummaryFixture(
    p,
    total: dur('3 h 31 min', 12660000),
    plays: 90,
    perDevice: [
      api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: dur('2 h 38 min', 9480000)),
      api.DeviceTotal(deviceId: 'd2', deviceName: 'Phone', time: dur('53 min', 3180000)),
    ],
  );
}

const _right = Offset(345, 400);
const _left = Offset(10, 400);

Future<void> pumpStory(WidgetTester t, FakeBackend b, RecordingAudio a, {RecapPage page = const RecapPage()}) async {
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(overrides: [youBackendProvider.overrideWithValue(b), ...stateOverridesNoRecapAudio, audioSettingsProvider.overrideWith(FakeAudio.new), privateSessionProvider.overrideWith(FakePrivate.new), recapAudioProvider.overrideWithValue(a)], child: phone360(page)));
  await settleStory(t);
}

Future<void> settleStory(WidgetTester t) async {
  for (var i = 0; i < 4; i++) {
    await t.pump(const Duration(milliseconds: 300));
  }
}

/// The parts of the opening line, one Text each (a part never splits mid-phrase).
List<String> linePartsOf(WidgetTester t) => [
  for (final w in t.widgetList<Text>(find.descendant(of: find.byKey(const Key('recapLine')), matching: find.byType(Text)))) w.data!,
];

Finder card(String id) => find.byKey(ValueKey('card:$id'));

const order = ['opening', 'guess', 'artist', 'song', 'top5', 'genre', 'age', 'genres', 'summary'];

void main() {
  group('data functions', () {
    test('the period is the last 365 days up to now', () {
      final now = DateTime(2026, 12, 9, 10);
      final p = yearInMusicPeriod(now);
      expect(p.kind, api.StatsPeriodKind.custom);
      expect(p.to, now.millisecondsSinceEpoch);
      expect(p.from, now.subtract(const Duration(days: 365)).millisecondsSinceEpoch);
      expect(p.year, isNull);
    });

    test('listening age: peak decade by plays, median year, share by decade', () {
      final age = listeningAgeFromTracks(yearSongs)!;
      expect(age.peakDecade, 1990);
      // total 396; half 198; sorted 1991(40) 1994(96) 1996(80)=216 -> 1996
      expect(age.medianReleaseYear, 1996);
      expect([for (final d in age.shareByDecade) d.decade], [1990, 2000, 2010]);
      expect(age.shareByDecade.first.share, closeTo(286 / 396, 1e-9));
      expect(age.shareByDecade.fold<double>(0, (a, d) => a + d.share), closeTo(1, 1e-9));
    });

    test('listening age needs five songs with a year', () {
      expect(listeningAgeFromTracks(yearSongs.take(4).toList()), isNull);
      final undated = [for (final t in yearSongs) top(t.rank, tk(t.track.id, 'a1', null, const []), t.plays)];
      expect(listeningAgeFromTracks(undated), isNull);
      expect(releaseYearOf(tk('x', 'a', 1987, const [])), 1987);
    });

    test('genres count ignores case and blanks', () {
      final g = [
        api.TopGenre(rank: 1, name: 'Dream pop', plays: 3, time: dur('1 h')),
        api.TopGenre(rank: 2, name: 'dream pop', plays: 2, time: dur('1 h')),
        api.TopGenre(rank: 3, name: 'Folk', plays: 1, time: dur('1 h')),
        api.TopGenre(rank: 4, name: ' ', plays: 1, time: dur('1 h')),
      ];
      expect(genresCount(g), 2);
      expect(genresCount(const []), 0);
    });

    test('the best streak counts only when it ended inside the period', () {
      final now = DateTime(2026, 12, 9, 10);
      final p = yearInMusicPeriod(now);
      api.Streaks streak(String? end, [int days = 30]) => api.Streaks(currentDays: 0, longestDays: days, longestEnd: end);
      expect(bestStreakInPeriod(streak('2026-11-09'), p), 30);
      expect(bestStreakInPeriod(streak('2026-12-09'), p), 30, reason: 'ended today');
      expect(bestStreakInPeriod(streak('2025-12-09'), p), 30, reason: 'the first day of the period');
      expect(bestStreakInPeriod(streak('2025-12-03'), p), isNull, reason: 'ended before the period');
      expect(bestStreakInPeriod(streak('2022-03-01'), p), isNull);
      expect(bestStreakInPeriod(streak('2026-12-20'), p), isNull, reason: 'after now');
      expect(bestStreakInPeriod(streak(null), p), isNull);
      expect(bestStreakInPeriod(streak('not a date'), p), isNull);
      expect(bestStreakInPeriod(streak('2026-11-09', 0), p), isNull);
    });

    test('clip picks', () {
      expect(clipForArtist(yearSongs, 'a2')!.id, 't2');
      expect(clipForArtist(yearSongs, 'zz'), isNull);
      expect(clipForGenre(yearSongs, 'dream POP')!.id, 't2');
      expect(clipForGenre(yearSongs, 'jazz'), isNull);
      expect(clipForDecade(yearSongs, 2000)!.id, 't4');
      expect(clipForDecade(yearSongs, 1970), isNull);
      expect(clipForTopFive(yearSongs)!.id, 't2');
      expect(clipForTopFive(yearSongs.take(1).toList())!.id, 't1');
      expect(clipForTopFive(const []), isNull);
    });
  });

  group('the story', () {
    testWidgets('opens on the title with no year, then the total and the line', (t) async {
      final b = yearBackend();
      await pumpStory(t, b, RecordingAudio());
      expect(find.text('Your year in music'), findsOneWidget);
      expect(find.text('The last 12 months'), findsOneWidget);
      expect(find.textContaining(RegExp(r'20\d\d')), findsNothing);
      expect(find.byKey(const Key('recapTotal')), findsOneWidget);
      expect(find.text('70 h'), findsOneWidget);
      expect(b.lastPeriod!.kind, api.StatsPeriodKind.custom);
      expect(b.calls, containsAll(['topTracks:200', 'topGenres:200']));
      expect(b.lastPeriod!.to! - b.lastPeriod!.from!, const Duration(days: 365).inMilliseconds);
    });

    testWidgets('all phones are one number, a PC is split out', (t) async {
      await pumpStory(t, TwoPhones(), RecordingAudio());
      expect(linePartsOf(t), ['90 plays ·', '30-day best streak']);
      await t.pumpWidget(const SizedBox());
      await pumpStory(t, yearBackend(), RecordingAudio());
      expect(linePartsOf(t), ['1000 plays ·', 'Phone 50 h ·', 'PC 20 h ·', '30-day best streak']);
    });

    testWidgets('tap the right side for next and the left side for back', (t) async {
      await pumpStory(t, yearBackend(), RecordingAudio());
      expect(card('opening'), findsOneWidget);
      await t.tapAt(_right);
      await settleStory(t);
      expect(card('guess'), findsOneWidget);
      await t.tapAt(_right);
      await settleStory(t);
      expect(card('artist'), findsOneWidget);
      await t.tapAt(_left);
      await settleStory(t);
      expect(card('guess'), findsOneWidget);
      await t.tapAt(_left);
      await t.tapAt(_left); // the first card stays the first card
      await settleStory(t);
      expect(card('opening'), findsOneWidget);
    });

    testWidgets('the guess buttons work and do not go to the next card', (t) async {
      await pumpStory(t, yearBackend(), RecordingAudio());
      await t.tapAt(_right);
      await settleStory(t);
      await t.tap(find.byKey(const Key('guess:a1')));
      await settleStory(t);
      expect(card('guess'), findsOneWidget);
      expect(find.byKey(const Key('guessResult')), findsOneWidget);
    });

    testWidgets('moves on by itself after the card time, and stays on the last card', (t) async {
      await pumpStory(t, yearBackend(), RecordingAudio());
      await t.pump(const Duration(seconds: 8));
      expect(card('opening'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(milliseconds: 400));
      expect(card('guess'), findsOneWidget);
      for (var i = 0; i < 12; i++) {
        await t.pump(storyCardTime + const Duration(milliseconds: 10));
      }
      await settleStory(t);
      expect(card('summary'), findsOneWidget);
      await t.pump(const Duration(seconds: 30));
      expect(card('summary'), findsOneWidget);
      await t.tapAt(_right);
      await settleStory(t);
      expect(card('summary'), findsOneWidget, reason: 'no auto-close and no tap past the end');
    });

    testWidgets('reduced motion still moves on', (t) async {
      t.platformDispatcher.accessibilityFeaturesTestValue = const _NoMotion();
      addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await pumpStory(t, yearBackend(), RecordingAudio());
      await t.pump(storyCardTime + const Duration(milliseconds: 10));
      await settleStory(t);
      expect(card('guess'), findsOneWidget);
    });

    testWidgets('press and hold pauses, letting go resumes', (t) async {
      final a = RecordingAudio();
      await pumpStory(t, yearBackend(), a);
      await t.pump(const Duration(seconds: 5));
      final g = await t.startGesture(_right);
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(seconds: 20));
      expect(card('opening'), findsOneWidget, reason: 'held: no time passes for the card');
      expect(a.events, contains('hold'));
      await g.up();
      await settleStory(t);
      expect(card('opening'), findsOneWidget, reason: 'letting go after a hold is not a tap');
      expect(a.events, contains('release'));
      await t.pump(const Duration(seconds: 1)); // about 7.5 s in: still on the first card
      expect(card('opening'), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await t.pump(const Duration(milliseconds: 400));
      expect(card('guess'), findsOneWidget);
    });

    testWidgets('the audio is told: enter, each clip, hold, release, leave', (t) async {
      final a = RecordingAudio();
      await pumpStory(t, yearBackend(), a);
      expect(a.events, ['enter', 'clip:t1']);
      const clips = ['t1', 'none', 't1', 't1', 't2', 't1', 't1', 't2', 't1'];
      for (var i = 1; i < order.length; i++) {
        await t.tapAt(_right);
        await settleStory(t);
        expect(card(order[i]), findsOneWidget, reason: order[i]);
        expect(a.events.last, 'clip:${clips[i]}', reason: order[i]);
      }
      await t.tapAt(_left);
      await settleStory(t);
      expect(a.events.last, 'clip:${clips[7]}');
      final g = await t.startGesture(_right);
      await t.pump(const Duration(milliseconds: 300));
      await g.up();
      await t.pump();
      expect(a.events.sublist(a.events.length - 2), ['hold', 'release']);
      await t.tap(find.byKey(const Key('recapClose')));
      await t.pump();
      expect(a.events.where((e) => e == 'leave'), hasLength(1));
      await t.pumpWidget(const SizedBox());
      expect(a.events.where((e) => e == 'leave'), hasLength(1), reason: 'leave is only said once');
    });

    testWidgets('every card has a share button, and a share tap keeps the card', (t) async {
      await pumpStory(t, yearBackend(), RecordingAudio());
      for (var i = 0; i < order.length; i++) {
        expect(card(order[i]), findsOneWidget, reason: order[i]);
        expect(find.byKey(const Key('recapShare')), findsOneWidget, reason: order[i]);
        await t.tap(find.byKey(const Key('recapShare')));
        await t.pump(const Duration(milliseconds: 50));
        expect(card(order[i]), findsOneWidget, reason: 'share on ${order[i]} must not count as next');
        await t.tapAt(_right);
        await settleStory(t);
      }
    });

    testWidgets('a card with no data is left out', (t) async {
      final b = FakeBackend() // no artists, three dated songs, one genre
        ..yearTracks = yearSongs.take(3).toList()
        ..yearGenres = [api.TopGenre(rank: 1, name: 'Dream pop', plays: 30, time: dur('2 h'))];
      await pumpStory(t, b, RecordingAudio());
      final seen = <String>[];
      for (var i = 0; i < 12; i++) {
        for (final id in order) {
          if (card(id).evaluate().isNotEmpty) seen.add(id);
        }
        await t.tapAt(_right);
        await settleStory(t);
      }
      expect(seen.toSet().toList(), ['opening', 'song', 'top5', 'genre', 'genres', 'summary']);
    });

    testWidgets('nothing played: a calm empty state', (t) async {
      await pumpStory(t, _Empty(), RecordingAudio());
      expect(find.text('No recap yet'), findsOneWidget);
      expect(find.byKey(const Key('recapShare')), findsNothing);
    });
  });
}

class _Empty extends FakeBackend {
  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async {
    final s = await super.statsSummary(p);
    return api.StatsSummary(
      period: p,
      totals: api.ListeningTotals(total: dur('0 min', 0), plays: 0, perDevice: const []),
      topTracks: const [],
      topArtists: const [],
      topAlbums: const [],
      topGenres: const [],
      streaks: s.streaks,
      heatmap: s.heatmap,
    );
  }
}

class _NoMotion implements AccessibilityFeatures {
  const _NoMotion();
  @override
  bool get disableAnimations => true;
  @override
  dynamic noSuchMethod(Invocation i) => false;
}
