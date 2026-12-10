import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart';
import 'package:serene_music/ui/mobile/browse/pages/search/tap_plays.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';

import 'fakes.dart';

/// Keeps recent searches in memory (search answers searchResult).
class _Data extends FakeData {
  _Data({this.recents = const [], super.searchResult});
  List<String> recents;
  @override
  Future<List<String>> recentSearches() async => recents;
  @override
  Future<void> saveRecentSearches(List<String> items) async => recents = items;
  @override
  Future<SearchView> search(String text, {required bool offline}) {
    return Future.value(searchResult);
  }
}

List<String> _labels(WidgetTester t) => t.widget<ChipRow>(find.byType(ChipRow)).labels;

void main() {
  group('#12 recent searches', () {
    testWidgets('each has a big x that removes just it', (tester) async {
      final data = _Data(recents: ['low tide', 'drift', 'night']);
      await pumpBrowse(tester, const SearchPage(), data: data);
      final x = find.byWidgetPredicate((w) => w is IconCircleButton && w.tooltip == 'Remove "drift"');
      expect(x, findsOneWidget);
      final size = tester.getSize(x);
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
      await tester.tap(x);
      await settle(tester);
      expect(data.recents, ['low tide', 'night']);
      expect(find.text('drift'), findsNothing);
      expect(find.text('night'), findsOneWidget);
    });

    testWidgets('Clear all empties the list and saves it', (tester) async {
      final data = _Data(recents: ['low tide', 'drift']);
      await pumpBrowse(tester, const SearchPage(), data: data);
      final clear = find.byKey(const ValueKey('clear-recents'));
      expect(tester.getSize(clear).height, greaterThanOrEqualTo(48));
      await tester.tap(clear);
      await settle(tester);
      expect(data.recents, isEmpty);
      expect(find.textContaining('Find something to play'), findsOneWidget);
    });
  });

  group('#13 chips', () {
    final result = SearchView(tracks: [track('t1', 'Drift Line')], albums: [album('al1', 'Low Tide')]);

    testWidgets('stay where they are while typing and when results change', (tester) async {
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: _Data(searchResult: result));
      Offset at(String l) => tester.getTopLeft(find.widgetWithText(SereneChip, l));
      final songs = at('Songs');
      final albums = at('Albums');
      final row = find.byKey(const ValueKey('search-chips'));
      final rowWidget = tester.widget(row);
      await tester.enterText(find.byType(TextField), 'drif');
      await tester.pump(const Duration(milliseconds: 100)); // inside the debounce
      expect(tester.widget(row), same(rowWidget));
      await tester.enterText(find.byType(TextField), 'drift l');
      await settle(tester);
      expect(at('Songs'), songs);
      expect(at('Albums'), albums);
      expect(tester.getSize(find.widgetWithText(SereneChip, 'Songs')).height, greaterThanOrEqualTo(48));
    });

    testWidgets('Local joins at the end offline', (tester) async {
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: _Data(searchResult: result), offline: true);
      expect(_labels(tester), ['All', 'Songs', 'Albums', 'Artists', 'Playlists', 'Local']);
    });

    testWidgets('Local shows online only when there are songs from this phone, and filters to them', (tester) async {
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: _Data(searchResult: result));
      expect(_labels(tester), isNot(contains('Local')));

      await tester.pumpWidget(const SizedBox()); // a fresh page, so it forgets the first search
      final mixed = SearchView(tracks: [track('t1', 'Drift Line'), track('t2', 'My Recording', local: true)]);
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: _Data(searchResult: mixed));
      expect(_labels(tester).last, 'Local');
      await tester.scrollUntilVisible(find.widgetWithText(SereneChip, 'Local'), 200, scrollable: find.descendant(of: find.byType(ChipRow), matching: find.byType(Scrollable)));
      await tester.tap(find.widgetWithText(SereneChip, 'Local'));
      await settle(tester);
      expect(find.text('My Recording'), findsWidgets);
      expect(find.text('Drift Line'), findsNothing);
    });
  });

  group('#11 what a tap plays', () {
    final t = track('t1', 'Drift Line');
    test('the setting values', () {
      expect(SearchTapPlays.parse(null), SearchTapPlays.song);
      expect(SearchTapPlays.parse('"album"'), SearchTapPlays.album);
      expect(SearchTapPlays.parse('artist'), SearchTapPlays.artist);
      expect(SearchTapPlays.parse('"nonsense"'), SearchTapPlays.song);
      expect(searchTapPlaysKey, 'search.tapPlays');
    });

    test('song, album and artist requests', () {
      expect(tapPlayFor(SearchTapPlays.song, t, 'q').tracks, [t]);
      final a = tapPlayFor(SearchTapPlays.album, t, 'q').ctx;
      expect((a.contextType, a.contextId), (ContextType.album, 'al1'));
      final r = tapPlayFor(SearchTapPlays.artist, t, 'q').ctx;
      expect((r.contextType, r.contextId), (ContextType.artist, 'ar1'));
      // No album id: falls back to just the song.
      final noAlbum = track('t9', 'X', album: null);
      expect(tapPlayFor(SearchTapPlays.album, noAlbum, 'q').ctx.contextType, ContextType.search);
    });

    Future<_Data> tapSong(WidgetTester tester, SearchTapPlays mode) async {
      final data = _Data(searchResult: SearchView(tracks: [track('t1', 'Drift Line'), track('t2', 'Green Hour')]));
      await pumpBrowse(
        tester,
        const SearchPage(initialQuery: 'drift'),
        data: data,
        extra: [searchTapPlaysProvider.overrideWith((ref) async => mode)],
      );
      await tester.tap(find.text('Green Hour'));
      await settle(tester);
      return data;
    }

    testWidgets('song: only that song', (tester) async {
      final data = await tapSong(tester, SearchTapPlays.song);
      expect(data.played.single, startsWith('tracks:[t2]:0:'));
    });

    testWidgets('album: the album, starting at the song', (tester) async {
      final data = await tapSong(tester, SearchTapPlays.album);
      expect(data.played.single, 'context:album:al1:t2:false');
    });

    testWidgets('artist: the artist, starting at the song', (tester) async {
      final data = await tapSong(tester, SearchTapPlays.artist);
      expect(data.played.single, 'context:artist:ar1:t2:false');
    });
  });

  group('#162 late results never move rows', () {
    testWidgets('versions arrive with the main results as rows below the songs, then the album grid', (tester) async {
      final data = _Data(
        searchResult: SearchView(
          tracks: [track('t1', 'Drift Line'), track('t2', 'Green Hour')],
          versions: [track('v1', 'Drift Line (Remix)', artist: 'Ossie Reed')],
          albums: [album('al1', 'Low Tide')],
        ),
      );
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data);
      expect(find.text('Other versions'), findsNothing);
      expect(find.text('Ossie Reed · Remix'), findsOneWidget);
      final remix = tester.getTopLeft(find.text('Ossie Reed · Remix')).dy;
      expect(remix, greaterThan(tester.getTopLeft(find.text('Green Hour')).dy));
      expect(tester.getTopLeft(find.text('Low Tide')).dy, greaterThan(remix));
    });
  });
}
