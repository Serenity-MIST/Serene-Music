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
    testWidgets('shows the section with up to 5 rows', (tester) async {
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
      expect(find.text('Other versions'), findsOneWidget);
      expect(find.text('Slowed · Mara Ellis'), findsOneWidget);
      expect(find.text('Live · Ossie Reed'), findsOneWidget);
      expect(find.textContaining('Remix '), findsNWidgets(3 + 3)); // titles and subtitles of rows 3..5
      expect(find.text('Drift Line (Remix 6)'), findsNothing);
    });

    testWidgets('uses the core versions of the top song, labelled by kind, without duplicates', (tester) async {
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
      expect(find.text('Remix · Ossie Reed'), findsOneWidget);
      expect(find.text('Sped up · Mara Ellis'), findsOneWidget);
      expect(find.text('Slowed · Mara Ellis'), findsNothing);
      expect(find.text('Live · Mara Ellis'), findsOneWidget);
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
      await tester.tap(find.text('Song · Mara Ellis').first);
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
