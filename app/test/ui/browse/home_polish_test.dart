// Home polish (fix round 2): backdrop, Jump back in first, Made for you last, the
// starter card, big tap targets and the offline look. The last two cases write the
// Flutter renders to build/screens/compare/home-r2-*.png (next to the board 05
// mockup, so the diff number is for the old template only).
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_polish.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart' show HomeCapsule, HomeJumpList;
import 'package:serene_music/ui/mobile/you/stats_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show YouRoute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_shelves.dart';
import 'package:serene_music/ui/mobile/browse/data.dart' show WeekListening;
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/extras/import/import.dart';

import '../../../tool/compare/harness.dart';
import 'compare_test.dart' show chrome, mock;
import 'fakes.dart';

Mix namedMix(String id, String title, String cover, {MixKind kind = MixKind.daily}) => Mix(
      id: id,
      kind: kind,
      title: title,
      subtitle: 'Mara Ellis and more',
      artworkUrls: ['cover://$cover'],
      tracks: [track('t1', 'First Light')],
      albums: const [],
      generatedAt: 0,
    );

RecentItem recentOf(ContextType t, String id, String title) => RecentItem(contextType: t, contextId: id, title: title, lastPlayedAt: 0);

void main() {
  subtitleTests();
  final mixes = [
    namedMix('m1', 'Daily Mix 1', 'lantern'),
    namedMix('m2', 'Daily Mix 2', 'north'),
    namedMix('m3', 'On Repeat', 'bloom', kind: MixKind.onRepeat),
    namedMix('m4', 'Release Radar', 'ember', kind: MixKind.releaseRadar),
    namedMix('m5', 'Top Songs 2026', 'dust', kind: MixKind.topSongs),
    namedMix('m6', 'Radio Mara', 'mist', kind: MixKind.radio),
  ];
  final recents = [
    recentOf(ContextType.playlist, 'p1', 'Night drive'),
    recentOf(ContextType.album, 'al1', 'Low Tide'),
    recentOf(ContextType.artist, 'ar1', 'Mara Ellis'),
    recentOf(ContextType.mix, 'm1', 'Daily Mix 1'),
    recentOf(ContextType.liked, 'liked', 'Liked Songs'),
  ];
  FakeData full() => FakeData(recent: recents, mixes: mixes, lists: [fakePlaylist('p1', 'Night drive')]);

  group('Home polish', () {
    testWidgets('online: backdrop, jump back in, made for you last; no Recently played', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full());
      expect(find.byType(HomeBackdrop), findsOneWidget);
      expect(find.byType(MadeForYouCarousel), findsNothing); // no hero any more
      expect(find.byType(HomeJumpList), findsOneWidget);
      expect(find.text('Jump back in'), findsOneWidget);
      expect(find.text('Recently played'), findsNothing);
      // The kind of each thing, in plain words.
      expect(find.text('Playlist'), findsOneWidget);
      expect(find.text('Album'), findsOneWidget);
      expect(find.text('Artist'), findsOneWidget);
      expect(find.text('Mix'), findsOneWidget);
      expect(find.text('Your likes'), findsOneWidget);
      // All 6 mixes are cards in one Made for you row.
      await tester.scrollUntilVisible(find.text('Made for you'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.byType(HomeCapsule), findsWidgets); // one card per mix in a single row
      expect(find.text('Daily Mix 2'), findsWidgets); // the capsule name is a marquee: it may hold a second copy for the loop
    });

    testWidgets('a playing song colours the backdrop', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full(), extra: [
        nowPlayingIdProvider.overrideWithValue('t1'),
        currentTintProvider.overrideWithValue(const Color(0xFF123456)),
      ]);
      expect(tester.widget<HomeBackdrop>(find.byType(HomeBackdrop)).tint, const Color(0xFF123456));
    });

    testWidgets('default order: Jump back in first, Made for you last, cards no taller than 200 dp at 360 dp', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full(), extra: [homeShelfStoreProvider.overrideWithValue(_NoSaved())]);
      final jump = tester.getTopLeft(find.text('Jump back in')).dy;
      await tester.scrollUntilVisible(find.text('Made for you'), 300, scrollable: find.byType(Scrollable).first);
      await tester.pump();
      // Jump back in is the first shelf; Made for you the last one on the list.
      final titles = [for (final p in defaultShelves()) p.id];
      expect(titles.first, 'jump');
      expect(titles.last, 'made');
      expect(jump, lessThan(500)); // on the first screen, not pushed down
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2; // 360 dp wide
      await tester.pump();
      await tester.scrollUntilVisible(find.byType(HomeCapsule).first, 300, scrollable: find.byType(Scrollable).first);
      for (final e in find.byType(HomeCapsule).evaluate()) {
        expect(tester.getSize(find.byWidget(e.widget)).height, lessThanOrEqualTo(200));
      }
    });

    testWidgets('chips are 40 dp or less to look at and 48 dp to touch', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full());
      final chip = find.widgetWithText(SereneChip, 'Mixes');
      expect(tester.getSize(chip).height, greaterThanOrEqualTo(48));
      final drawn = [for (final e in find.descendant(of: chip, matching: find.byType(DecoratedBox)).evaluate()) tester.getSize(find.byWidget(e.widget)).height];
      expect(drawn.reduce((a, b) => a < b ? a : b), lessThanOrEqualTo(40));
    });

    testWidgets('a long Jump back in title is not cut to a few letters at 360 dp', (tester) async {
      await loadSereneFonts(); // real Inter, not the wide test font
      tester.view.physicalSize = const Size(720, 1600);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: sereneTheme(),
        home: Scaffold(
          // The app lays out 400 wide and scales it by 0.9 on a 360 dp phone.
          body: Align(alignment: Alignment.topLeft, child: Transform.scale(scale: 0.9, alignment: Alignment.topLeft, child: SizedBox(width: 400, child: HomeJumpList(items: [
            JumpBackInItem(title: 'Hey There Delilah', subtitle: "Plain White T's"),
            JumpBackInItem(title: 'Mamellow Gold Anthems Vol 2', subtitle: 'Kelvin Momo'),
          ]))),
        ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 300));
      final para = tester.renderObject<RenderParagraph>(find.text('Hey There Delilah'));
      expect(para.didExceedMaxLines, isFalse, reason: 'size ${para.size} font ${para.text.style?.fontSize} fam ${para.text.style?.fontFamily} tile ${tester.getSize(find.byType(PressableSurface).first)}'); // shows in full, on up to two lines, no ellipsis
      expect(find.text("Plain White T's"), findsOneWidget);
      // Two tiles side by side in one row (the 2-per-row grid), the same row top.
      final a = tester.getTopLeft(find.text('Hey There Delilah'));
      final b = tester.getTopLeft(find.text('Mamellow Gold Anthems Vol 2'));
      expect(b.dx, greaterThan(a.dx + 100));
      expect((b.dy - a.dy).abs(), lessThan(30));
    });

    testWidgets('the This week card opens Stats and reads as a button', (tester) async {
      final data = _WeekData(recent: recents, mixes: mixes, lists: [fakePlaylist('p1', 'Night drive')]);
      final pushed = <Route<dynamic>>[];
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.7;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(ProviderScope(
        overrides: [browseDataProvider.overrideWithValue(data), homeShelfStoreProvider.overrideWithValue(_NoSaved()), ...pumpBrowseOverrides()],
        child: MaterialApp(theme: sereneTheme(), navigatorObservers: [_Pushes(pushed)], home: const Scaffold(body: HomePage())),
      ));
      await settle(tester);
      await tester.scrollUntilVisible(find.text('This week'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.bySemanticsLabel('This week, 7 h 4 min, open stats'), findsOneWidget);
      await tester.tap(find.text('This week'));
      await tester.pump(const Duration(milliseconds: 400));
      tester.takeException(); // Stats needs the core; only the push is checked
      expect(pushed.whereType<YouRoute<void>>().map((r) => r.page), [isA<StatsPage>()]);
    });

    testWidgets('the tile you are playing from is marked', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full(), extra: [
        playingContextProvider.overrideWithValue(const PlayContext(contextType: ContextType.album, contextId: 'al1', title: 'Low Tide')),
        isPlayingProvider.overrideWithValue(false),
      ]);
      expect(find.byType(NowPlayingBars), findsOneWidget);
    });

    testWidgets('tiles are at least 48 dp', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full());
      for (final e in find.descendant(of: find.byType(HomeJumpList), matching: find.byType(PressableSurface)).evaluate()) {
        expect(tester.getSize(find.byWidget(e.widget)).height, greaterThanOrEqualTo(48));
      }
    });

    testWidgets('a chip other than All drops the carousel', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full());
      await tester.tap(find.text('Mixes'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(MadeForYouCarousel), findsNothing);
      expect(find.text('Top Songs 2026'), findsWidgets); // marquee, see above
    });

    testWidgets('fresh install: one starter card with three big buttons', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: FakeData());
      expect(find.byType(HomeStarterCard), findsOneWidget);
      expect(find.text('Add a source'), findsOneWidget);
      expect(find.text('Scan files on this phone'), findsOneWidget);
      expect(find.text('Import a playlist'), findsOneWidget);
      expect(find.byType(MadeForYouCarousel), findsNothing);
      for (final label in ['Add a source', 'Scan files on this phone', 'Import a playlist']) {
        final b = find.ancestor(of: find.text(label), matching: find.byType(PressableSurface));
        expect(tester.getSize(b).height, greaterThanOrEqualTo(48));
      }
      await tester.ensureVisible(find.text('Import a playlist'));
      await tester.tap(find.text('Import a playlist'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ImportPlaylistPage), findsOneWidget);
    });

    testWidgets('an empty home with a library gets the plain empty state, not the starter', (tester) async {
      final data = FakeData(library: LibraryView(pinned: const [], items: [LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p9', 'Old'))]));
      await pumpBrowse(tester, const HomePage(), data: data);
      expect(find.byType(HomeStarterCard), findsNothing);
      expect(find.text('Nothing here yet'), findsOneWidget);
    });

    testWidgets('offline keeps the pill and the ready-offline sections under the backdrop', (tester) async {
      final data = FakeData(lists: [fakePlaylist('p1', 'Night drive'), fakePlaylist('p2', 'Work')], ready: {'p1'}, downloaded: {'t1'});
      await pumpBrowse(tester, const HomePage(), data: data, offline: true);
      expect(find.byType(HomeBackdrop), findsOneWidget);
      expect(find.byType(OfflinePill), findsOneWidget);
      expect(find.text('Ready offline'), findsOneWidget);
      expect(find.text('Needs a connection'), findsOneWidget);
    });

    test('kind labels', () {
      expect(contextKindLabel(ContextType.album), 'Album');
      expect(contextKindLabel(ContextType.local), 'On this phone');
    });
  });

  // Renders for the side-by-side (the diff % is against the old board 05 template).
  compareTest('home-r2-online', () => chrome(const HomePage(), tab: 0), mockup: mock('05-home-online', 'home_online'));
  compareTest('home-r2-offline', () => chrome(const HomePage(), tab: 0, offline: true), mockup: mock('05-home-offline', 'home_offline'), offline: true);
}

void subtitleTests() {
  test('jump subtitles never repeat the title', () {
    final liked = recentOf(ContextType.liked, 'liked', 'Liked Songs');
    expect(jumpSubtitle(liked, 210), '210 songs');
    expect(jumpSubtitle(liked, 0), 'Your likes');
    expect(jumpSubtitle(liked, null), 'Your likes');
    expect(jumpSubtitle(recentOf(ContextType.album, 'a', 'Album'), null), isNull);
    expect(jumpSubtitle(recentOf(ContextType.album, 'a', 'Low Tide'), null), 'Album');
  });
}

/// A shelf store with nothing saved: the default layout.
class _NoSaved implements HomeShelfStore {
  @override
  Future<String?> load() async => null;
  @override
  Future<void> save(String j) async {}
}

class _WeekData extends FakeData {
  _WeekData({super.recent, super.mixes, super.lists});
  @override
  Future<WeekListening?> weekListening() async => const WeekListening(total: '7 h 4 min', split: '', days: [10, 20, 0, 30, 5, 40, 60]);
}

class _Pushes extends NavigatorObserver {
  _Pushes(this.pushed);
  final List<Route<dynamic>> pushed;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) => pushed.add(route);
}
