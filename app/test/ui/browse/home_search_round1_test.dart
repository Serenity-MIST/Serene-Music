import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show TrackVersion, VersionKind;
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart';
import 'package:serene_music/ui/mobile/browse/pages/search/versions.dart';

import 'fakes.dart';

void main() {
  group('Search other versions', () {
    testWidgets('versions are plain rows in the one list, with their label', (tester) async {
      final data = FakeData(
        searchResult: SearchView(
          tracks: [track('t1', 'Drift Line')],
          versions: [
            track('v1', 'Drift Line (Slowed)'),
            track('v2', 'Drift Line - Live', artist: 'Ossie Reed'),
            for (var i = 3; i < 9; i++) track('v$i', 'Drift Line (Remix $i)'),
          ],
        ),
      );
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data);
      expect(find.text('Other versions'), findsNothing); // no section header
      expect(find.text('Mara Ellis · Slowed'), findsOneWidget);
      expect(find.text('Ossie Reed · Live'), findsOneWidget);
      expect(find.textContaining('Remix '), findsWidgets); // every version is a row
      expect(find.text('Drift Line (Remix 6)'), findsOneWidget);
    });

    testWidgets('ignores the core versions (they cost a second plugin round-trip); the title-split ones show', (tester) async {
      final data = FakeData(
        searchResult: SearchView(
          tracks: [track('t1', 'Drift Line')],
          versions: [track('v1', 'Drift Line (Slowed)'), track('v2', 'Drift Line - Live')],
        ),
        coreVersions: [
          TrackVersion(track: track('c1', 'Drift Line (Remix)', artist: 'Ossie Reed'), versionKind: VersionKind.remix),
          TrackVersion(track: track('v1', 'Drift Line (Slowed)'), versionKind: VersionKind.spedUp),
        ],
      );
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data);
      expect(find.text('Ossie Reed · Remix'), findsNothing);
      expect(find.text('Mara Ellis · Slowed'), findsOneWidget);
      expect(find.text('Mara Ellis · Live'), findsOneWidget);
    });

    testWidgets('is hidden when there are no versions', (tester) async {
      final data = FakeData(searchResult: SearchView(tracks: [track('t1', 'Drift Line')]));
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data);
      expect(find.text('Songs'), findsWidgets);
      expect(find.text('Other versions'), findsNothing);
    });

    test('version label', () {
      expect(versionLabel('Song (slowed + reverb)'), 'Slowed + reverb');
      expect(versionLabel('Song - Live'), 'Live');
    });
  });

  group('Artist name tap', () {
    testWidgets('tapping the artist line of a row opens the artist page', (tester) async {
      final data = FakeData(searchResult: SearchView(tracks: [track('t1', 'Drift Line'), track('t2', 'Green Hour')]));
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data);
      await tester.tap(find.text('Mara Ellis').first);
      await settle(tester);
      expect(find.byType(ArtistPageView), findsOneWidget);
    });
  });

  group('Home week bars', () {
    test('always seven bars with a stub and the busiest day full', () {
      final h = HomeWeekBars.heights([0, 0, 0, 0, 0, 0, 3]);
      expect(h.length, 7);
      expect(h.first, HomeWeekBars.stubPx);
      expect(h.last, HomeWeekBars.maxPx);
      expect(HomeWeekBars.heights(const []).every((x) => x == HomeWeekBars.stubPx), isTrue);
      expect(HomeWeekBars.heights([5, 10]).length, 7);
    });

    testWidgets('draws seven bars', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: HomeWeekBars(minutes: [0, 0, 1, 0, 0, 0, 2]))));
      expect(find.descendant(of: find.byType(HomeWeekBars), matching: find.byType(Container)), findsNWidgets(7));
    });
  });
}
