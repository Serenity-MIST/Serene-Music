import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/async_view.dart' show FailedSectionPill;
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/pages/album/album_parts.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart' show greetingFor;
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/shell/app_shell.dart';

import 'fakes.dart';

void main() {
  final songs = [track('t1', 'First Light'), track('t2', 'Drift Line'), track('t3', 'Green Hour')];

  group('Home', () {
    testWidgets('online shows recents, mixes and playlists', (tester) async {
      final data = FakeData(
        recent: const [
          RecentItem(contextType: ContextType.album, contextId: 'al1', title: 'Low Tide', lastPlayedAt: 0),
        ],
        mixes: [mix('m1', 'Daily Mix 1', MixKind.daily), mix('m2', 'On Repeat', MixKind.onRepeat)],
        lists: [fakePlaylist('p1', 'Night drive')],
      );
      await pumpBrowse(tester, const HomePage(), data: data);
      expect(find.text('Jump back in'), findsOneWidget);
      expect(find.text('Low Tide'), findsOneWidget);
      await tester.scrollUntilVisible(find.text('Made for you'), 300, scrollable: find.byType(Scrollable).first);
      expect(find.text('Made for you'), findsWidgets);
      expect(find.text('Daily Mix 1'), findsWidgets);
      expect(find.text('On Repeat'), findsWidgets);
      expect(find.byType(OfflinePill), findsNothing);
      // Chips filter the sections: Playlists shows the playlists, hides the mixes.
      expect(find.text('Playlists'), findsOneWidget);
      await tester.tap(find.text('Playlists'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Your playlists'), findsOneWidget);
      expect(find.text('Night drive'), findsOneWidget);
      expect(find.text('Daily Mix 1'), findsNothing);
      expect(find.text('Jump back in'), findsNothing);
    });

    testWidgets('greeting follows the time of day', (tester) async {
      expect(greetingFor(DateTime(2026, 1, 1, 8)), 'Good morning');
      expect(greetingFor(DateTime(2026, 1, 1, 14)), 'Good afternoon');
      expect(greetingFor(DateTime(2026, 1, 1, 21)), 'Good evening');
    });

    testWidgets('offline shows the pill and downloaded playlists first', (tester) async {
      final data = FakeData(
        lists: [fakePlaylist('p1', 'Night drive'), fakePlaylist('p2', 'Work')],
        ready: {'p1'},
        downloaded: {'t1', 't2'},
      );
      await pumpBrowse(tester, const HomePage(), data: data, offline: true);
      expect(find.byType(OfflinePill), findsOneWidget);
      expect(find.text('Ready offline'), findsOneWidget);
      expect(find.text('Needs a connection'), findsOneWidget);
      // Downloaded playlist sits above the greyed one.
      expect(tester.getTopLeft(find.text('Night drive')).dy, lessThan(tester.getTopLeft(find.text('Work')).dy));
      // Serene is for playing: no download marks (the user, 26 Dec 2026).
      expect(find.byType(DownloadedMark), findsNothing);
      expect(find.byType(SereneDownloadMark), findsNothing);
    });

    testWidgets('shows an error with retry', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: FakeData(fail: true));
      expect(find.byType(ErrorState), findsOneWidget);
    });

    testWidgets('shows the starter card on a fresh install', (tester) async {
      await pumpBrowse(tester, const HomePage(), data: FakeData());
      expect(find.text('Add a source'), findsOneWidget);
    });
  });

  group('Search', () {
    testWidgets('online shows one list: songs, then the album and the artist, no sections', (tester) async {
      final data = FakeData(
        searchResult: SearchView(
          tracks: songs,
          albums: [album('al1', 'Low Tide')],
          artists: const [Artist(id: 'ar1', name: 'Mara Ellis', genres: [])],
        ),
      );
      await pumpBrowse(tester, const SearchPage(), data: data);
      expect(find.text('Recent searches'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'mara ellis');
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);
      expect(find.byType(TopResultCard), findsNothing);
      expect(find.text('Top result'), findsNothing);
      expect(find.text('Albums and playlists'), findsNothing);
      expect(find.text('First Light'), findsOneWidget);
      expect(find.text('Low Tide'), findsOneWidget); // the album, in the grid after the songs
      expect(find.text('Artist'), findsOneWidget);
      expect(data.lastOffline, false);
    });

    testWidgets('offline uses the device search and shows only songs that can play', (tester) async {
      final data = FakeData(
        downloaded: {'t1', 't2'},
        searchResult: SearchView(tracks: songs, offline: true),
      );
      await pumpBrowse(tester, const SearchPage(), data: data, offline: true);
      await tester.enterText(find.byType(TextField), 'light');
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);
      // (lastOffline is not checked: the "more results" line also asks the online search.)
      expect(find.byType(OfflinePill), findsOneWidget);
      // First Light and Drift Line are rows, Green Hour (not on the phone) is hidden.
      expect(find.byType(TopResultCard), findsNothing);
      final rows = tester.widgetList<TrackRow>(find.byType(TrackRow)).toList();
      expect(rows.length, 2);
      expect(rows.any((r) => r.unavailableOffline), false);
      expect(find.text('Green Hour'), findsNothing);
    });

    testWidgets('no results shows an empty state', (tester) async {
      await pumpBrowse(tester, const SearchPage(), data: FakeData());
      await tester.enterText(find.byType(TextField), 'zzz');
      await tester.pump(const Duration(milliseconds: 500));
      await settle(tester);
      expect(find.textContaining('No results'), findsOneWidget);
    });
  });

  group('Library', () {
    testWidgets('shows pinned, entries, chips and the downloaded item', (tester) async {
      final data = FakeData(
        downloaded: {'t1', 't2'},
        tracks: songs,
        library: LibraryView(
          pinned: [const LibraryEntry(kind: LibraryEntryKind.liked, count: 12)],
          items: [
            LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Low tide mornings')),
            LibraryEntry(kind: LibraryEntryKind.album, count: 10, album: album('al1', 'Paper Boats')),
          ],
        ),
      );
      await pumpBrowse(tester, const LibraryPage(), data: data);
      expect(find.text('Library'), findsOneWidget);
      expect(find.text('Pinned'), findsOneWidget);
      expect(find.text('Liked Songs'), findsOneWidget);
      expect(find.text('Low tide mornings'), findsOneWidget);
      expect(find.text('Downloaded songs'), findsOneWidget);
      expect(find.text('Playlists'), findsOneWidget);
      expect(find.text('Recent'), findsOneWidget);
    });

    testWidgets('empty library', (tester) async {
      await pumpBrowse(tester, const LibraryPage(), data: FakeData());
      expect(find.textContaining('Your library is empty'), findsOneWidget);
      expect(find.text('New playlist'), findsOneWidget);
    });
  });

  group('Detail pages', () {
    testWidgets('album: tap a song plays it in context', (tester) async {
      final data = FakeData(tracks: songs);
      await pumpBrowse(tester, const AlbumPageView('al1'), data: data);
      expect(find.text('Low Tide'), findsWidgets);
      expect(find.byType(AlbumTrackRow), findsNWidgets(3));
      await tester.tap(find.text('Drift Line'));
      await settle(tester);
      expect(data.played.single, 'context:album:al1:t2:false');
      await tester.tap(find.text('Shuffle'));
      await settle(tester);
      expect(data.played.last, 'context:album:al1:null:true');
    });

    testWidgets('album: download asks before using mobile data', (tester) async {
      final data = FakeData(tracks: songs, mobileConfirm: true);
      await pumpBrowse(tester, const AlbumPageView('al1'), data: data);
      await tester.tap(find.byKey(const Key('albumDownload')));
      await settle(tester);
      expect(find.text('Download on mobile data?'), findsOneWidget);
      await tester.tap(find.widgetWithText(PrimaryButton, 'Download'));
      await settle(tester);
      expect(data.calls, ['dlAlbum:al1:false', 'dlAlbum:al1:true']);
    });

    testWidgets('album: more sheet queues and hides a song', (tester) async {
      final data = FakeData(tracks: songs);
      await pumpBrowse(tester, const AlbumPageView('al1'), data: data);
      await tester.longPress(find.byType(AlbumTrackRow).first);
      await settle(tester);
      expect(find.text('Play next'), findsOneWidget);
      expect(find.text('Add to playlist'), findsOneWidget);
      expect(find.text('Hide song'), findsOneWidget);
      await tester.tap(find.text('Add to queue'));
      await settle(tester);
      expect(data.calls, ['queue:[t1]']);
    });

    testWidgets('album offline: only downloaded songs play', (tester) async {
      final data = FakeData(tracks: songs, downloaded: {'t2'});
      await pumpBrowse(tester, const AlbumPageView('al1'), data: data, offline: true);
      await tester.tap(find.text('Play'));
      await settle(tester);
      expect(data.played.single, 'tracks:[t2]:0:album:false');
    });

    testWidgets('playlist page and mix page render', (tester) async {
      final data = FakeData(tracks: songs, mixes: [mix('m1', 'Daily Mix 1', MixKind.daily)]);
      await pumpBrowse(tester, const PlaylistPageView('p1'), data: data);
      expect(find.text('Low tide mornings'), findsOneWidget);
      expect(find.byType(TrackRow), findsNWidgets(3));
      await pumpBrowse(tester, const MixPageView('m1'), data: data);
      expect(find.text('Daily Mix 1'), findsOneWidget);
    });

    testWidgets('playlist: partly kept shows the capsule with Get all, no pencil', (tester) async {
      final data = FakeData(tracks: songs, downloaded: {'t1'});
      await pumpBrowse(tester, const PlaylistPageView('p1'), data: data);
      // The title scrolls when it does not fit, which draws the text twice.
      expect(find.text('Downloaded · 1 of 3'), findsWidgets);
      expect(find.text('Plays offline as is'), findsOneWidget);
      expect(find.text('Get all 3'), findsOneWidget);
      expect(find.text('by you · 3 songs · 10 min'), findsOneWidget);
      expect(find.byWidgetPredicate((w) => w is SereneIcon && w.icon == SereneIcons.edit), findsNothing);
    });

    testWidgets('playlist: fully kept shows the pencil, the switch and no arrow marks', (tester) async {
      final data = FakeData(tracks: songs, downloaded: {'t1', 't2', 't3'});
      await pumpBrowse(tester, const PlaylistPageView('p1'), data: data);
      expect(find.text('Downloaded · 3 of 3'), findsOneWidget);
      expect(find.text('Kept on this phone'), findsOneWidget);
      expect(find.byType(SereneSwitch), findsOneWidget);
      expect(find.text('Get all 3'), findsNothing);
      expect(find.byWidgetPredicate((w) => w is SereneIcon && w.icon == SereneIcons.edit), findsOneWidget);
      expect(find.byType(DownloadedMark), findsNothing);
    });

    testWidgets('playlist offline: the capsule says how many are skipped', (tester) async {
      final data = FakeData(tracks: songs, downloaded: {'t1'});
      await pumpBrowse(tester, const PlaylistPageView('p1'), data: data, offline: true);
      expect(find.text('Offline · the other 2 are skipped'), findsOneWidget);
      expect(find.text('Get all 3'), findsNothing);
      final rows = tester.widgetList<TrackRow>(find.byType(TrackRow)).toList();
      expect(rows.where((r) => r.unavailableOffline).length, 2);
    });

    testWidgets('artist page shows popular songs and albums', (tester) async {
      final data = FakeData(tracks: songs);
      await pumpBrowse(tester, const ArtistPageView('ar1'), data: data);
      expect(find.text('Mara Ellis'), findsWidgets);
      expect(find.text('Popular'), findsOneWidget);
      expect(find.text('Follow'), findsOneWidget);
      expect(find.text('Albums'), findsOneWidget);
    });

    testWidgets('liked songs and downloaded songs pages', (tester) async {
      final data = FakeData(tracks: songs);
      await pumpBrowse(tester, const LikedSongsPage(), data: data);
      expect(find.text('Liked Songs'), findsOneWidget);
      await pumpBrowse(tester, const DownloadedSongsPage(), data: data);
      expect(find.text('Downloaded songs'), findsOneWidget);
    });

    testWidgets('empty album shows a message', (tester) async {
      await pumpBrowse(tester, const AlbumPageView('al1'), data: FakeData());
      expect(find.text('No songs yet'), findsOneWidget);
    });

    testWidgets('album error shows retry', (tester) async {
      await pumpBrowse(tester, const AlbumPageView('al1'), data: FakeData(fail: true));
      expect(find.byType(FailedSectionPill), findsOneWidget);
    });
  });

  group('Shell', () {
    testWidgets('switches tabs and shows the mini player slot', (tester) async {
      final data = FakeData();
      await pumpBrowse(
        tester,
        const AppShell(
          miniPlayer: SizedBox(key: Key('mini'), height: 40),
          pages: [Text('home-root'), Text('search-root'), Text('library-root'), Text('profile-root')],
        ),
        data: data,
        extra: [shellHasTrackProvider.overrideWithValue(true)],
      );
      expect(find.text('home-root'), findsOneWidget);
      expect(find.byKey(const Key('mini')), findsOneWidget);
      await tester.tap(find.text('Library'));
      await settle(tester);
      expect(find.text('library-root'), findsOneWidget);
      await tester.tap(find.text('Profile'));
      await settle(tester);
      expect(find.text('profile-root'), findsOneWidget);
    });

    testWidgets('mini player hides when nothing plays', (tester) async {
      await pumpBrowse(
        tester,
        const AppShell(
          miniPlayer: SizedBox(key: Key('mini'), height: 40),
          pages: [Text('a'), Text('b'), Text('c'), Text('d')],
        ),
        data: FakeData(),
        extra: [shellHasTrackProvider.overrideWithValue(false)],
      );
      expect(find.byKey(const Key('mini')), findsNothing);
    });
  });
}
