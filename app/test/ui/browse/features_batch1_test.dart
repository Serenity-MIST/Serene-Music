// Mood mixes, genre mixes, skip in a playlist, smart playlists, and the playlist
// mosaic on Home's Jump back in.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/actions.dart';
import 'package:serene_music/ui/mobile/browse/features/genre_chips.dart';
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart';
import 'package:serene_music/ui/mobile/browse/features/mood_mix.dart';
import 'package:serene_music/ui/mobile/browse/features/smart_playlist_page.dart';
import 'package:serene_music/ui/mobile/browse/features/smart_rules.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/home_page.dart';
import 'package:serene_music/ui/mobile/browse/playlist_cover.dart';

import 'fakes.dart';

Track gtrack(String id, List<String> genres) => Track(
      id: id,
      title: 'Song $id',
      artists: const [ArtistCredit(artistId: 'ar1', name: 'Mara Ellis', featured: false)],
      artistDisplay: 'Mara Ellis',
      albumId: 'al1',
      albumTitle: 'Low Tide',
      durationMs: 200000,
      genres: genres,
      credits: const [],
      isLocal: false,
    );

class Fx extends HomeExtrasBackend {
  Fx({this.mood = const [], this.genre = const [], Set<String>? skipped, this.rules, this.smartList = const []}) : skippedSet = {...?skipped};
  final List<Track> mood;
  final List<Track> genre;
  final Set<String> skippedSet;
  final List<SmartRule>? rules;
  final List<Track> smartList;
  final calls = <String>[];

  @override
  Future<List<Track>> moodMix(MoodKind m) async {
    calls.add('mood:${m.name}');
    return mood;
  }

  @override
  Future<List<Track>> genreMix(String g) async {
    calls.add('genre:$g');
    return genre;
  }

  @override
  Future<List<String>> skipped(String playlistId) async => skippedSet.toList();
  @override
  Future<void> setSkipped(String playlistId, String trackId, bool s) async => calls.add('skip:$playlistId:$trackId:$s');
  @override
  Future<List<SmartRule>?> smartRules(String id) async => broken ? throw StateError('x') : rules;
  bool broken = false;
  @override
  Future<List<Track>> smartTracks(String id) async => smartList;
  @override
  Future<Playlist> createSmart(String name, List<SmartRule> r) async {
    calls.add('create:$name:${[for (final x in r) '${x.field.name}=${x.value}'].join(',')}');
    return fakePlaylist('new1', name);
  }

  @override
  Future<void> updateSmart(String id, List<SmartRule> r) async => calls.add('update:$id:${r.length}');
  @override
  Future<List<HomePin>> pins() async => const [];
  @override
  Future<List<OnThisDayItem>> onThisDay(int limit) async => const [];
  @override
  Future<List<SnoozedTrack>> snoozed() async => const [];
}

Future<void> pump(WidgetTester t, Fx fx, Widget page, {FakeData? data}) => pumpBrowse(
      t,
      page,
      data: data ?? FakeData(tracks: [track('t1', 'First Light')]),
      extra: [homeExtrasBackendProvider.overrideWithValue(fx)],
    );

void main() {
  group('rules', () {
    test('what the editor says becomes what the core is told', () {
      expect(const RuleDraft(RuleKind.notPlayedMonths, n: 3).toRule(), const SmartRule(field: SmartRuleField.notPlayedWithinDays, value: '90'));
      expect(const RuleDraft(RuleKind.addedMonths, n: 12).toRule(), const SmartRule(field: SmartRuleField.addedWithinDays, value: '360'));
      expect(const RuleDraft(RuleKind.underMinutes, n: 4).toRule(), const SmartRule(field: SmartRuleField.durationUnderS, value: '240'));
      expect(const RuleDraft(RuleKind.liked).toRule().field, SmartRuleField.liked);
      expect(const RuleDraft(RuleKind.genre, text: ' Jazz ').toRule(), const SmartRule(field: SmartRuleField.genre, value: 'Jazz'));
    });

    test('saved rules read back, and one not changed is saved as it was', () {
      for (final d in [
        const RuleDraft(RuleKind.liked),
        const RuleDraft(RuleKind.notPlayedMonths, n: 3),
        const RuleDraft(RuleKind.overMinutes, n: 6),
        const RuleDraft(RuleKind.genre, text: 'Rock'),
        const RuleDraft(RuleKind.rating, n: 4),
      ]) {
        final back = RuleDraft.fromRule(d.toRule());
        expect(back.kind, d.kind);
        expect(back.toRule(), d.toRule());
      }
      for (final r in const [
        SmartRule(field: SmartRuleField.artist, value: 'Mara'),
        SmartRule(field: SmartRuleField.playedWithinDays, value: '10'),
      ]) {
        expect(RuleDraft.fromRule(r).toRule(), r);
      }
      final changed = RuleDraft.fromRule(const SmartRule(field: SmartRuleField.playedWithinDays, value: '10')).withN(2);
      expect(changed.toRule().value, '60');
      expect(changed.label, 'Played in the last 2 months');
      expect(const RuleDraft(RuleKind.notPlayedMonths, n: 3).label, 'Not played in 3 months');
      expect(const RuleDraft(RuleKind.underMinutes, n: 1).label, 'Under 1 minute');
    });

    test('commonGenres counts one genre once whatever its case', () {
      final g = commonGenres([gtrack('a', ['rock', 'Indie']), gtrack('b', ['Rock']), gtrack('c', ['Rock', 'jazz'])]);
      expect(g.first, 'Rock');
      expect(g, containsAll(['Indie', 'Jazz']));
      expect(g.length, 3);
    });
  });

  group('mood and genre mixes', () {
    testWidgets('five mood chips; tapping one plays that mix', (t) async {
      final fx = Fx(mood: [gtrack('t1', const [])]);
      final data = FakeData(tracks: [track('t1', 'First Light')]);
      await pump(t, fx, const Scaffold(body: MoodShelf()), data: data);
      await t.scrollUntilVisible(find.text('Party'), 100, scrollable: find.byType(Scrollable).first);
      expect(find.text('Party'), findsOneWidget);
      await t.ensureVisible(find.text('Calm')); // scrollUntilVisible stops while Calm is still half off the left edge
      await t.pump();
      expect(find.text('Calm'), findsOneWidget);
      await t.tap(find.text('Calm'));
      await t.pump(const Duration(milliseconds: 300));
      expect(fx.calls, ['mood:calm']);
      expect(data.played.single, 'tracks:[t1]:0:other:false');
    });

    testWidgets('an empty mood mix says so and plays nothing', (t) async {
      final fx = Fx();
      final data = FakeData();
      await pump(t, fx, const Scaffold(body: MoodShelf()), data: data);
      await t.tap(find.text('Calm'));
      await t.pump(const Duration(milliseconds: 400));
      expect(data.played, isEmpty);
      expect(find.textContaining('No Calm songs yet'), findsOneWidget);
    });

    testWidgets('genre chips make a 30-song mix of that genre', (t) async {
      final fx = Fx(genre: [gtrack('t1', const [])]);
      final data = FakeData(tracks: [track('t1', 'First Light')]);
      await pump(t, fx, Scaffold(body: GenreChips(tracks: [gtrack('a', ['rock']), gtrack('b', ['Rock', 'jazz'])])), data: data);
      expect(find.text('Rock'), findsOneWidget);
      expect(find.text('Jazz'), findsOneWidget);
      await t.tap(find.text('Rock'));
      await t.pump(const Duration(milliseconds: 300));
      expect(fx.calls, ['genre:Rock']);
      expect(data.played.single, startsWith('tracks:[t1]'));
    });

    testWidgets('no genres, no chips', (t) async {
      await pump(t, Fx(), Scaffold(body: GenreChips(tracks: [gtrack('a', const [])])));
      expect(find.text('Mix from one genre'), findsNothing);
    });
  });

  group('skip in this playlist', () {
    Future<void> openMenu(WidgetTester t, Fx fx, {String? playlistId}) async {
      await pump(
        t,
        fx,
        Consumer(builder: (c, ref, _) {
          ref.watch(skippedInPlaylistProvider('p1'));
          return Center(child: GestureDetector(onTap: () => showTrackMore(c, ref, track('t1', 'First Light'), playlistId: playlistId), child: const Text('GO')));
        }),
      );
      await t.pump(const Duration(milliseconds: 200));
      await t.tap(find.text('GO'));
      await t.pump(const Duration(milliseconds: 500));
    }

    testWidgets('the menu from a playlist offers it, and sets the skip', (t) async {
      final fx = Fx();
      await openMenu(t, fx, playlistId: 'p1');
      await t.ensureVisible(find.text('Skip in this playlist'));
      await t.tap(find.text('Skip in this playlist'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['skip:p1:t1:true']);
    });

    testWidgets("a skipped song's menu says Don't skip", (t) async {
      final fx = Fx(skipped: {'t1'});
      await openMenu(t, fx, playlistId: 'p1');
      await t.ensureVisible(find.text("Don't skip"));
      await t.tap(find.text("Don't skip"));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['skip:p1:t1:false']);
    });

    testWidgets('outside a playlist there is no such item', (t) async {
      await openMenu(t, Fx());
      expect(find.text('Skip in this playlist'), findsNothing);
      expect(find.text('Pin to Home'), findsOneWidget);
    });

    testWidgets('on the playlist page a skipped row is greyed and tagged', (t) async {
      final data = FakeData(lists: [fakePlaylist('p1', 'Night drive')], tracks: [track('t1', 'First Light'), track('t2', 'Second Wind')]);
      await pump(t, Fx(skipped: {'t2'}), const PlaylistPageView('p1'), data: data);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Mara Ellis · skipped here'), findsOneWidget);
      expect(find.text('Mara Ellis'), findsOneWidget);
    });
  });

  group('smart playlists', () {
    testWidgets('a smart playlist page shows its rules tag, which opens the editor', (t) async {
      final data = FakeData(lists: [fakePlaylist('p1', 'Old favourites')], tracks: [track('t1', 'First Light')]);
      final fx = Fx(rules: const [SmartRule(field: SmartRuleField.liked, value: '')], smartList: [track('t1', 'First Light')]);
      await pump(t, fx, const PlaylistPageView('p1'), data: data);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Smart playlist · rules'), findsOneWidget);
      await t.ensureVisible(find.text('Smart playlist · rules'));
      await t.tap(find.text('Smart playlist · rules'));
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.byType(SmartPlaylistPage), findsOneWidget);
    });

    testWidgets('the editor of a saved smart playlist shows its rules and the count', (t) async {
      final fx = Fx(rules: const [SmartRule(field: SmartRuleField.liked, value: '')], smartList: [track('t1', 'First Light')]);
      await pump(t, fx, const SmartPlaylistPage(playlistId: 'p1'));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Smart rules'), findsOneWidget);
      expect(find.text('Liked songs'), findsOneWidget);
      expect(find.textContaining('1 songs match right now'), findsOneWidget);
      await t.tap(find.text('Save rules'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['update:p1:1']);
    });

    testWidgets('rules that could not be read cannot be saved over', (t) async {
      final fx = Fx(rules: const [SmartRule(field: SmartRuleField.liked, value: '')])..broken = true;
      await pump(t, fx, const SmartPlaylistPage(playlistId: 'p1'));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Save rules'), findsNothing);
      fx.broken = false;
      await t.tap(find.text('Try again'));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Liked songs'), findsOneWidget);
    });

    testWidgets('an ordinary playlist has no rules tag', (t) async {
      final data = FakeData(lists: [fakePlaylist('p1', 'Night drive')], tracks: [track('t1', 'First Light')]);
      await pump(t, Fx(), const PlaylistPageView('p1'), data: data);
      await t.pump(const Duration(seconds: 1));
      expect(find.text('Smart playlist · rules'), findsNothing);
    });

    testWidgets('add a rule, set its number, name it, create', (t) async {
      final fx = Fx();
      await pump(t, fx, const SmartPlaylistPage());
      await t.tap(find.text('Add a rule'));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.text('Not played for a while'));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Not played in 3 months'), findsWidgets);
      await t.tap(find.byWidgetPredicate((w) => w is IconCircleButton && w.tooltip == 'More'));
      await t.pump();
      expect(find.text('Not played in 4 months'), findsWidgets);
      await t.tap(find.text('Done'));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.text('Add a rule'));
      await t.pump(const Duration(milliseconds: 500));
      await t.tap(find.text('Liked'));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.text('Liked songs'), findsOneWidget);
      await t.tap(find.text('Create'));
      await t.pump(const Duration(milliseconds: 500));
      await t.enterText(find.byType(TextField), 'Old favourites');
      await t.pump();
      await t.tap(find.text('Save'));
      await t.pump(const Duration(milliseconds: 500));
      expect(fx.calls, ['create:Old favourites:notPlayedWithinDays=120,liked=']);
    });

    testWidgets('saving with no rules says to add one', (t) async {
      final fx = Fx();
      await pump(t, fx, const SmartPlaylistPage());
      await t.tap(find.text('Create'));
      await t.pump(const Duration(milliseconds: 400));
      expect(find.text('Add at least one rule first.'), findsOneWidget);
      expect(fx.calls, isEmpty);
    });
  });

  group('Home', () {
    testWidgets('a playlist tile in Jump back in is drawn by PlaylistCover', (t) async {
      final data = FakeData(
        recent: const [RecentItem(contextType: ContextType.playlist, contextId: 'p1', title: 'Night drive', lastPlayedAt: 0)],
        lists: [fakePlaylist('p1', 'Night drive')],
        tracks: [track('t1', 'First Light')],
      );
      await pump(t, Fx(), const HomePage(), data: data);
      await t.pump(const Duration(seconds: 2));
      expect(find.text('Night drive'), findsWidgets);
      expect(find.byType(PlaylistCover), findsWidgets);
    });

    testWidgets('the mood shelf sits on Home', (t) async {
      final data = FakeData(lists: [fakePlaylist('p1', 'Night drive')], tracks: [track('t1', 'First Light')]);
      await pump(t, Fx(), const HomePage(), data: data);
      await t.pump(const Duration(seconds: 2));
      expect(find.text('Mood mixes'), findsOneWidget);
      expect(find.text('Calm'), findsOneWidget);
    });
  });
}
