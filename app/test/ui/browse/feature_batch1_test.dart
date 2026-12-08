import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart';
import 'package:serene_music/ui/mobile/browse/list_tools.dart';
import 'package:serene_music/ui/mobile/browse/pages/album/album_parts.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library/library_item.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';

import 'fakes.dart';

class _Data extends FakeData {
  _Data({super.tracks, super.library, super.ready, super.liked});
  final created = <String>[];
  final added = <String>[];
  @override
  Future<Playlist> createPlaylist(String name) async {
    created.add(name);
    return fakePlaylist('new1', name);
  }

  @override
  Future<void> addToPlaylist(String playlistId, List<String> trackIds) async => added.add('$playlistId:$trackIds');
}

LibraryItem _pl(String id, String name) =>
    LibraryItem(LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist(id, name)), offline: false, ready: const {});
LibraryItem _al(String id, String title, String? date) => LibraryItem(
  LibraryEntry(
    kind: LibraryEntryKind.album,
    count: 5,
    album: Album(id: id, title: title, artists: const [], artistDisplay: 'X', genres: const [], releaseDate: date),
  ),
  offline: false,
  ready: const {},
);

void main() {
  final songs = [
    track('t1', 'First Light', artist: 'Beyoncé'),
    track('t2', 'Drift Line'),
    track('t3', 'Green Hour', artist: 'Zoë Marsh'),
  ];

  group('#9 in-list search', () {
    test('matches title, artist and album, ignoring case and accents', () {
      expect(filterTracks(songs, 'beyonce').map((t) => t.id), ['t1']);
      expect(filterTracks(songs, 'ZOE').map((t) => t.id), ['t3']);
      expect(filterTracks(songs, 'drift').map((t) => t.id), ['t2']);
      expect(filterTracks(songs, 'low tide').length, 3); // album name
      expect(filterTracks(songs, 'drift mara').map((t) => t.id), ['t2']); // every word
      expect(filterTracks(songs, 'nothing here'), isEmpty);
    });

    test('empty or null text keeps the whole list', () {
      expect(filterTracks(songs, ''), songs);
      expect(filterTracks(songs, null), songs);
      expect(filterTracks(songs, '   '), songs);
    });

    testWidgets('typing filters Liked Songs and clearing restores it', (tester) async {
      await pumpBrowse(tester, const LikedSongsPage(), data: _Data(tracks: songs));
      expect(find.text('First Light'), findsOneWidget);
      await tester.tap(find.text('Search in this list'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'beyonce');
      await settle(tester);
      expect(find.text('First Light'), findsOneWidget);
      expect(find.text('Drift Line'), findsNothing);
      await tester.enterText(find.byType(TextField), 'zzz');
      await settle(tester);
      expect(find.textContaining('No songs match'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '');
      await settle(tester);
      expect(find.text('Drift Line'), findsOneWidget);
      expect(find.text('Green Hour'), findsOneWidget);
    });

    testWidgets('an album page can be searched too', (tester) async {
      await pumpBrowse(tester, const AlbumPageView('al1'), data: _Data(tracks: songs));
      expect(find.byType(AlbumTrackRow), findsNWidgets(3));
      await tester.tap(find.text('Search in this list'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'green');
      await settle(tester);
      expect(find.byType(AlbumTrackRow), findsOneWidget);
    });
  });

  group('#71 save as playlist', () {
    testWidgets('creates a playlist from all liked songs', (tester) async {
      final data = _Data(tracks: songs);
      await pumpBrowse(tester, const LikedSongsPage(), data: data);
      await tester.tap(find.text('Save as playlist'));
      await settle(tester);
      await tester.tap(find.text('Create'));
      await settle(tester);
      expect(data.created, ['Liked Songs']);
      expect(data.added, ['new1:[t1, t2, t3]']);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('saves only what the search left', (tester) async {
      final data = _Data(tracks: songs);
      await pumpBrowse(tester, const LikedSongsPage(), data: data);
      await tester.tap(find.text('Search in this list'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'drift');
      await settle(tester);
      await tester.tap(find.text('Save as playlist'));
      await settle(tester);
      await tester.tap(find.text('Create'));
      await settle(tester);
      expect(data.created.single, 'Liked Songs: drift');
      expect(data.added.single, 'new1:[t2]');
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('#15 swipe a song row', () {
    testWidgets('right adds to the queue and the row stays', (tester) async {
      final data = _Data(tracks: songs);
      await pumpBrowse(tester, const LikedSongsPage(), data: data);
      await tester.drag(find.text('Drift Line'), const Offset(600, 0));
      await settle(tester);
      expect(data.calls, contains('queue:[t2]'));
      expect(find.text('Drift Line'), findsOneWidget);
      expect(find.text('Added Drift Line to the queue'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('left likes a song that is not liked', (tester) async {
      final data = _Data(tracks: songs);
      await pumpBrowse(tester, const LikedSongsPage(), data: data);
      await tester.drag(find.text('Drift Line'), const Offset(-600, 0));
      await settle(tester);
      expect(data.calls, contains('like:t2:true'));
      expect(find.text('Drift Line'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
    });

    testWidgets('left unlikes a song that is liked', (tester) async {
      final data = _Data(tracks: songs, liked: {'t2'});
      await pumpBrowse(tester, const LikedSongsPage(), data: data);
      await tester.drag(find.text('Drift Line'), const Offset(-600, 0));
      await settle(tester);
      expect(data.calls, contains('like:t2:false'));
      await tester.pump(const Duration(seconds: 4));
    });
  });

  group('#21 album sorts', () {
    final albums = [_al('a', 'Old', '2019-05-01'), _al('b', 'New', '2024-01-10'), _al('c', 'Undated', null), _al('d', 'Mid', '2021')];
    test('newest first, no date last', () {
      final out = sortAlbums(albums, LibrarySortKey.newest, const {});
      expect(out.map((i) => i.title), ['New', 'Mid', 'Old', 'Undated']);
    });

    test('most played first, ties keep order', () {
      final out = sortAlbums(albums, LibrarySortKey.mostPlayed, const {'a': 5, 'd': 5, 'b': 9});
      expect(out.map((i) => i.title), ['New', 'Old', 'Mid', 'Undated']);
    });

    test('core sorts leave the list alone', () {
      expect(sortAlbums(albums, LibrarySortKey.recent, const {}), albums);
    });

    testWidgets('Library offers the album sorts only on the Albums chip', (tester) async {
      final data = _Data(
        library: LibraryView(
          pinned: const [],
          items: [
            LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Mix')),
            LibraryEntry(kind: LibraryEntryKind.album, count: 3, album: album('a', 'Old Album')),
          ],
        ),
      );
      await pumpBrowse(tester, const LibraryPage(), data: data, extra: [albumPlaysProvider.overrideWith((ref) async => {'a': 3})]);
      // Playlists chip: Recent -> A-Z -> Creator -> Recent
      for (final expected in ['A–Z', 'Creator', 'Recent']) {
        await tester.tap(find.byWidgetPredicate((w) => w is Text && w.data == 'Recent' || w is Text && w.data == 'A–Z' || w is Text && w.data == 'Creator').first);
        await settle(tester);
        expect(find.text(expected), findsOneWidget);
      }
      await tester.tap(find.text('Albums'));
      await settle(tester);
      for (final expected in ['A–Z', 'Creator', 'Newest', 'Most played', 'Recent']) {
        await tester.tap(find.byWidgetPredicate((w) => w is Text && const {'Recent', 'A–Z', 'Creator', 'Newest', 'Most played'}.contains(w.data)).first);
        await settle(tester);
        expect(find.text(expected), findsOneWidget);
      }
    });
  });

  group('#18 Library quick filters', () {
    final ready = {'p1'};
    LibraryItem liked() => LibraryItem(const LibraryEntry(kind: LibraryEntryKind.liked, count: 4), offline: false, ready: const {});
    bool pass(LibraryItem i, QuickFilter? f) => passesQuickFilter(i, f, downloadedPlaylists: ready, localPlaylists: {'p2'});

    test('Downloaded, Local and Liked pick the right entries', () {
      expect(pass(_pl('p1', 'A'), QuickFilter.downloaded), isTrue);
      expect(pass(_pl('p2', 'B'), QuickFilter.downloaded), isFalse);
      expect(pass(_pl('p2', 'B'), QuickFilter.local), isTrue);
      expect(pass(_pl('p1', 'A'), QuickFilter.local), isFalse);
      expect(pass(liked(), QuickFilter.liked), isTrue);
      expect(pass(_pl('p1', 'A'), QuickFilter.liked), isFalse);
      expect(pass(_pl('p1', 'A'), null), isTrue);
    });

    testWidgets('the chips narrow the list and tapping again clears', (tester) async {
      final data = _Data(
        ready: {'p1'},
        library: LibraryView(
          pinned: const [],
          items: [
            LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Offline mix')),
            LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p2', 'Online mix')),
          ],
        ),
      );
      await pumpBrowse(tester, const LibraryPage(), data: data, extra: [localPlaylistIdsProvider.overrideWith((ref) async => {'p2'})]);
      expect(find.text('Offline mix'), findsOneWidget);
      expect(find.text('Online mix'), findsOneWidget);
      expect(find.byType(SereneChip), findsWidgets);

      await tester.tap(find.widgetWithText(SereneChip, 'Downloaded'));
      await settle(tester);
      expect(find.text('Offline mix'), findsOneWidget);
      expect(find.text('Online mix'), findsNothing);

      await tester.tap(find.widgetWithText(SereneChip, 'Local'));
      await settle(tester);
      expect(find.text('Offline mix'), findsNothing);
      expect(find.text('Online mix'), findsOneWidget);

      await tester.tap(find.widgetWithText(SereneChip, 'Local'));
      await settle(tester);
      expect(find.text('Offline mix'), findsOneWidget);
      expect(find.text('Online mix'), findsOneWidget);
    });
  });
}
