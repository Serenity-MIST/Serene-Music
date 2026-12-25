// Home shelves (hide / reorder / failed pill) and "no replay on return".
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/library_changes_provider.dart' show mixesChangedProvider, playsChangedProvider;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_shelves.dart';
import 'package:serene_music/ui/mobile/shell/shell.dart';

import 'fakes.dart';

class MemShelfStore implements HomeShelfStore {
  MemShelfStore([this.json]);
  String? json;
  int saves = 0;
  @override
  Future<String?> load() async => json;
  @override
  Future<void> save(String j) async {
    json = j;
    saves++;
  }
}

/// A fake whose recents, mixes or week can be made to fail on their own.
class FlakyData extends FakeData {
  FlakyData({super.recent, super.mixes, super.lists, super.tracks, this.failRecent = false, this.failMixes = false, this.failWeek = false});
  bool failRecent;
  bool failMixes;
  bool failWeek;
  int recentCalls = 0;
  @override
  Future<List<RecentItem>> recentlyPlayed(int limit) {
    recentCalls++;
    if (failRecent) return Future.error(Exception('recent boom'));
    return super.recentlyPlayed(limit);
  }

  @override
  Future<List<Mix>> homeMixes() => failMixes ? Future.error(Exception('mix boom')) : super.homeMixes();
  @override
  Future<WeekListening?> weekListening() => failWeek
      ? Future.error(Exception('week boom'))
      : Future.value(const WeekListening(total: '3 h', split: 'Mostly evenings', days: [10, 20, 0, 30, 5, 40, 60]));
}

Mix _mix(String id, String title, MixKind kind) => mix(id, title, kind);

List<Mix> _mixes() => [for (var i = 1; i <= 6; i++) _mix('m$i', 'Mix number $i', i <= 2 ? MixKind.daily : MixKind.onRepeat)];
List<RecentItem> _recents() => [
      const RecentItem(contextType: ContextType.album, contextId: 'al1', title: 'Low Tide', lastPlayedAt: 0),
      const RecentItem(contextType: ContextType.playlist, contextId: 'p1', title: 'Night drive', lastPlayedAt: 0),
      const RecentItem(contextType: ContextType.artist, contextId: 'ar1', title: 'Mara Ellis', lastPlayedAt: 0),
      const RecentItem(contextType: ContextType.liked, contextId: 'liked', title: 'Liked Songs', lastPlayedAt: 0),
    ];

FlakyData flaky({bool failRecent = false, bool failMixes = false, bool failWeek = false}) => FlakyData(
      recent: _recents(),
      mixes: _mixes(),
      lists: [fakePlaylist('p1', 'Night drive')],
      tracks: [track('t1', 'First Light')],
      failRecent: failRecent,
      failMixes: failMixes,
      failWeek: failWeek,
    );

Future<void> pumpHome(WidgetTester tester, FlakyData data, MemShelfStore store, {double height = 2400}) async {
  await pumpBrowse(tester, const HomePage(), data: data, extra: [homeShelfStoreProvider.overrideWithValue(store), homeExtrasBackendProvider.overrideWithValue(const NoExtras())]);
  if (height != 2400) {
    tester.view.physicalSize = Size(1080, height);
    await tester.pump();
  }
  await tester.pump(const Duration(seconds: 2));
}

double top(WidgetTester t, String text) => t.getTopLeft(find.text(text)).dy;

Future<void> longPress(WidgetTester t, String text) async {
  await t.ensureVisible(find.text(text));
  await t.pump();
  await t.longPress(find.text(text));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  group('shelf layout file', () {
    test('defaults, tolerant reading, round trip', () {
      expect([for (final p in parseShelves(null)) p.id], homeShelfIds);
      expect([for (final p in parseShelves('not json')) p.id], homeShelfIds);
      final p = parseShelves('[{"id":"week","hidden":true},{"id":"nope"},{"id":"week"},{"id":"jump"}]');
      expect([for (final s in p) s.id], ['pins', 'mood', 'week', 'jump', 'onthisday', 'made']); // pins and mood join at the top, the rest at the end
      // A layout that is just the old default (no hides) gets the new default order.
      final oldDefault = encodeShelves([for (final id in ['pins', 'mood', 'jump', 'more', 'week', 'onthisday']) HomeShelfPref(id)]);
      expect([for (final x in parseShelves(oldDefault)) x.id], ['jump', 'pins', 'mood', 'week', 'onthisday', 'made']);
      // A custom order is kept.
      expect([for (final x in parseShelves('[{"id":"week"},{"id":"jump"}]')) x.id], ['pins', 'mood', 'week', 'jump', 'onthisday', 'made']);
      expect(defaultShelves().first.id, 'jump');
      expect(defaultShelves().last.id, 'made');
      expect(p.firstWhere((s) => s.id == 'week').hidden, isTrue);
      expect(parseShelves(encodeShelves(p)), p);
      expect(homeShelvesKey, 'home.shelves');
      // Settings' "Reset Home layout" writes []: the default order, nothing hidden.
      expect(parseShelves('[]'), defaultShelves());
      expect(parseShelves('[]').any((s) => s.hidden), isFalse);
    });
  });

  group('Home shelves', () {
    testWidgets('long-press a title: Hide, Move up, Move down, Reset, all big rows', (tester) async {
      await pumpHome(tester, flaky(), MemShelfStore());
      await longPress(tester, 'Made for you');
      for (final l in ['Hide', 'Move up', 'Move down', 'Reset Home layout']) {
        expect(find.text(l), findsOneWidget);
        expect(tester.getSize(find.ancestor(of: find.text(l), matching: find.byType(SizedBox)).first).height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('hide removes the shelf, saves it, and a pill brings it back', (tester) async {
      final store = MemShelfStore();
      await pumpHome(tester, flaky(), store);
      await longPress(tester, 'Made for you');
      await tester.tap(find.text('Hide'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Made for you'), findsNothing);
      expect(store.json, contains('"id":"made","hidden":true'));
      await tester.scrollUntilVisible(find.textContaining('Show all'), 300, scrollable: find.byType(Scrollable).first);
      await tester.tap(find.textContaining('Show all'));
      await tester.pump();
      await tester.scrollUntilVisible(find.text('Made for you'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Made for you'), findsOneWidget);
      expect(store.json, isNot(contains('true'))); // shown again, in the order they had
      expect(store.json, contains('"id":"made"'));
    });

    testWidgets('move down swaps with the next shelf; first can not move up', (tester) async {
      final store = MemShelfStore();
      await pumpHome(tester, flaky(), store);
      // "Jump back in" is the first shelf (no pins here).
      expect(top(tester, 'Jump back in'), lessThan(top(tester, 'Mood mixes')));
      await longPress(tester, 'Jump back in');
      await tester.tap(find.text('Move up')); // disabled: the dialog stays
      await tester.pump();
      expect(find.text('Move down'), findsOneWidget);
      await tester.tap(find.text('Move down'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(top(tester, 'Mood mixes'), lessThan(top(tester, 'Jump back in')));
      expect(store.json!.indexOf('"mood"'), lessThan(store.json!.indexOf('"jump"')));
    });

    testWidgets('a saved layout is used, and Reset puts it back', (tester) async {
      final store = MemShelfStore('[{"id":"made","hidden":false},{"id":"jump","hidden":false},{"id":"week","hidden":false}]');
      await pumpHome(tester, flaky(), store);
      expect(top(tester, 'Made for you'), lessThan(top(tester, 'Jump back in')));
      await longPress(tester, 'Jump back in');
      await tester.tap(find.text('Reset Home layout'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(top(tester, 'Jump back in'), lessThan(top(tester, 'Made for you')));
    });
  });

  group('Reset from Settings', () {
    testWidgets('reset() shows the default order at once and stores []', (tester) async {
      final store = MemShelfStore('[{"id":"made","hidden":false},{"id":"jump","hidden":true},{"id":"week","hidden":false}]');
      await pumpHome(tester, flaky(), store);
      expect(find.text('Jump back in'), findsNothing);
      final saves = store.saves;
      ProviderScope.containerOf(tester.element(find.byType(HomePage))).read(homeShelvesProvider.notifier).reset();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Jump back in'), findsOneWidget);
      expect(top(tester, 'Jump back in'), lessThan(top(tester, 'Made for you')));
      expect(store.json, '[]');
      expect(store.saves, saves + 1);
    });
  });

  group('A failed shelf stays in place', () {
    testWidgets('Jump back in: pill under its title, tap retries', (tester) async {
      final data = flaky(failRecent: true);
      await pumpHome(tester, data, MemShelfStore());
      expect(find.text('Jump back in'), findsOneWidget);
      expect(find.textContaining('Try again'), findsOneWidget);
      expect(find.byType(ErrorState), findsNothing);
      expect(find.text('Made for you'), findsOneWidget); // the other shelves are untouched
      final before = data.recentCalls;
      data.failRecent = false;
      await tester.tap(find.textContaining('Try again'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(data.recentCalls, greaterThan(before));
      expect(find.textContaining('Try again'), findsNothing);
      expect(find.text('Low Tide'), findsOneWidget);
    });

    testWidgets('This week and Made for you fail the same way', (tester) async {
      await pumpHome(tester, flaky(failWeek: true), MemShelfStore());
      await tester.scrollUntilVisible(find.textContaining('Try again'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('This week'), findsOneWidget);
      expect(find.textContaining('Try again'), findsOneWidget);
    });

    testWidgets('mixes fail: Made for you keeps its place with a pill', (tester) async {
      await pumpHome(tester, flaky(failMixes: true), MemShelfStore());
      expect(find.text('Made for you'), findsOneWidget);
      expect(find.textContaining('Try again'), findsOneWidget);
      expect(find.text('Jump back in'), findsOneWidget);
    });

    testWidgets('the pill is at least 48 dp tall', (tester) async {
      await pumpHome(tester, flaky(failRecent: true), MemShelfStore());
      expect(tester.getSize(find.ancestor(of: find.textContaining('Try again'), matching: find.byType(PressableSurface)).first).height, greaterThanOrEqualTo(48));
    });
  });

  group('No replay on return', () {
    Future<void> pumpShell(WidgetTester tester, FlakyData data) async {
      tester.view.physicalSize = const Size(1080, 1200);
      tester.view.devicePixelRatio = 2.7;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [
          browseDataProvider.overrideWithValue(data),
          playsChangedProvider.overrideWithValue(0),
          mixesChangedProvider.overrideWithValue(0),
          networkKindProvider.overrideWith((ref) => Stream.value(NetworkKind.wifi)),
          homeShelfStoreProvider.overrideWithValue(MemShelfStore()),
          homeExtrasBackendProvider.overrideWithValue(const NoExtras()),
          shellHasTrackProvider.overrideWithValue(false),
        ],
        child: MaterialApp(
          theme: sereneTheme(),
          home: AppShell(pages: [const HomePage(), const Text('search-root'), const Text('library-root'), const Text('profile-root')]),
        ),
      ));
      await tester.pump(const Duration(seconds: 2));
    }

    double offset(WidgetTester t) => PrimaryScrollController.of(t.element(find.byType(HomePage))).offset;
    List<double> riseOpacities(WidgetTester t) =>
        [for (final o in t.widgetList<Opacity>(find.descendant(of: find.descendant(of: find.byType(HomePage), matching: find.byType(SereneRise)), matching: find.byType(Opacity)))) o.opacity];

    testWidgets('tab switch keeps the scroll and does not fade in again', (tester) async {
      await pumpShell(tester, flaky());
      await tester.scrollUntilVisible(find.text('Made for you'), 200, scrollable: find.descendant(of: find.byType(HomePage), matching: find.byType(Scrollable)).first);
      await tester.pump(const Duration(seconds: 1));
      final at = offset(tester);
      expect(at, greaterThan(0));
      await tester.tap(find.text('Search'));
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Home'));
      await tester.pump(); // one frame: a replay would start from 0 opacity
      expect(offset(tester), at);
      expect(riseOpacities(tester), everyElement(1.0));
    });

    testWidgets('back from an album keeps the scroll and does not fade in again', (tester) async {
      await pumpShell(tester, flaky());
      await tester.scrollUntilVisible(find.text('Low Tide'), 200, scrollable: find.descendant(of: find.byType(HomePage), matching: find.byType(Scrollable)).first);
      await tester.pump(const Duration(seconds: 1));
      var at = offset(tester);
      expect(at, greaterThan(0));
      await tester.ensureVisible(find.text('Low Tide'));
      await tester.pump();
      at = offset(tester); // after the scroll that brought the tile into reach
      await tester.tap(find.text('Low Tide'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AlbumPageView), findsOneWidget);
      Navigator.of(tester.element(find.byType(AlbumPageView))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(offset(tester), at);
      expect(riseOpacities(tester), everyElement(1.0));
      await tester.pump(const Duration(seconds: 1));
      expect(offset(tester), at);
    });
  });
}

/// Pins and On this day have nothing to show, so only the shelves under test appear.
class NoExtras extends HomeExtrasBackend {
  const NoExtras();
  @override
  Future<List<HomePin>> pins() async => const [];
  @override
  Future<List<OnThisDayItem>> onThisDay(int limit) async => const [];
}
