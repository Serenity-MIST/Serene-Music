// Home polish (fix round 2): carousel + backdrop, Jump back in, More mixes, the
// starter card, big tap targets and the offline look. The last two cases write the
// Flutter renders to build/screens/compare/home-r2-*.png (next to the board 05
// mockup, so the diff number is for the old template only).
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_polish.dart';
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
    testWidgets('online: backdrop, carousel, jump back in, more mixes; no Recently played', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full());
      expect(find.byType(HomeBackdrop), findsOneWidget);
      expect(find.byType(MadeForYouCarousel), findsOneWidget);
      expect(find.byType(JumpBackInGrid), findsOneWidget);
      expect(find.text('Jump back in'), findsOneWidget);
      expect(find.text('Recently played'), findsNothing);
      // The kind of each thing, in plain words.
      expect(find.text('Playlist'), findsOneWidget);
      expect(find.text('Album'), findsOneWidget);
      expect(find.text('Artist'), findsOneWidget);
      expect(find.text('Mix'), findsOneWidget);
      expect(find.text('Your likes'), findsOneWidget);
      // 6 mixes: 4 ride in the carousel, the other 2 are in More mixes.
      expect(tester.widget<MadeForYouCarousel>(find.byType(MadeForYouCarousel)).items.length, 4);
      await tester.scrollUntilVisible(find.text('More mixes'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Top Songs 2026'), findsWidgets); // the capsule name is a marquee: it may hold a second copy for the loop
      expect(find.text('Radio Mara'), findsOneWidget);
      expect(find.text('Release Radar'), findsNothing);
    });

    testWidgets('the backdrop follows the card in view', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full());
      SereneCover? tinted() => tester.widget<HomeBackdrop>(find.byType(HomeBackdrop)).cover;
      expect(tinted(), SereneCover.lantern);
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(tinted(), SereneCover.north);
    });

    testWidgets('a playing song colours the backdrop first, a swipe hands it to the cards', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full(), extra: [
        nowPlayingIdProvider.overrideWithValue('t1'),
        currentTintProvider.overrideWithValue(const Color(0xFF123456)),
      ]);
      HomeBackdrop b() => tester.widget<HomeBackdrop>(find.byType(HomeBackdrop));
      expect(b().tint, const Color(0xFF123456));
      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(b().tint, isNull);
      expect(b().cover, SereneCover.north);
    });

    testWidgets('the hero says Made for you, opens the mix and plays it', (tester) async {
      final data = full();
      await pumpBrowse(tester, const HomePage(), data: data);
      expect(find.text('Made for you'), findsWidgets);
      await tester.tap(find.byType(PlayDisc).first);
      await tester.pump();
      expect(data.played, ['context:mix:m1:null:false']);
    });

    testWidgets('the tile you are playing from is marked', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full(), extra: [
        playingContextProvider.overrideWithValue(const PlayContext(contextType: ContextType.album, contextId: 'al1', title: 'Low Tide')),
        isPlayingProvider.overrideWithValue(false),
      ]);
      expect(find.byType(NowPlayingBars), findsOneWidget);
    });

    testWidgets('tiles and the hero play button are at least 48 dp', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: full());
      for (final e in find.descendant(of: find.byType(JumpBackInGrid), matching: find.byType(PressableSurface)).evaluate()) {
        expect(tester.getSize(find.byWidget(e.widget)).height, greaterThanOrEqualTo(48));
      }
      for (final e in find.ancestor(of: find.byType(PlayDisc), matching: find.byType(SizedBox)).evaluate().take(1)) {
        final s = tester.getSize(find.byWidget(e.widget));
        expect(s.shortestSide, greaterThanOrEqualTo(48));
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
