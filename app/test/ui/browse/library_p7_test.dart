// Library top on one line (U4), albums and artists that take in your songs (P7),
// Home Albums / Artists from the stats (U9, B5), and rows built ahead of a fling (U3).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart' show albumPlaysProvider;
import 'package:serene_music/ui/mobile/browse/pages/home_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library/library_derived.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

import 'fakes.dart';
import 'library_chips.dart';

Track song(String id, String title, {String? albumId = 'al1', String albumTitle = 'Low Tide', String artistId = 'ar1', String artist = 'Mara Ellis', bool featured = false}) => Track(
  id: id,
  title: title,
  artists: [ArtistCredit(artistId: artistId, name: artist, featured: featured)],
  artistDisplay: artist,
  albumId: albumId,
  albumTitle: albumTitle,
  durationMs: 200000,
  genres: const [],
  credits: const [],
  isLocal: false,
);

class _Data extends FakeData {
  _Data({
    super.library,
    super.recent,
    this.likedSongs = const [],
    this.downloadedSongs = const [],
    this.topAlbums = const [],
    this.topArtists = const [],
    this.statsFail = false,
  });
  final List<Track> likedSongs;
  final List<Track> downloadedSongs;
  final List<RecentItem> topAlbums;
  final List<RecentItem> topArtists;
  final bool statsFail;
  @override
  Future<List<Track>> likedTracks() async => likedSongs;
  @override
  Future<List<Track>> downloadedTracks() async => downloadedSongs;
  @override
  Future<List<RecentItem>> playedAlbums(int limit) async => statsFail ? throw Exception('stats') : topAlbums;
  @override
  Future<List<RecentItem>> playedArtists(int limit) async => statsFail ? throw Exception('stats') : topArtists;
}

LibraryEntry savedAlbum(String id, String title, {int? count}) =>
    LibraryEntry(kind: LibraryEntryKind.album, count: 1, album: Album(id: id, title: title, artists: const [], artistDisplay: 'Mara Ellis', genres: const [], trackCount: count));
LibraryEntry followed(String id, String name) => LibraryEntry(kind: LibraryEntryKind.artist, count: 1, artist: Artist(id: id, name: name, genres: const []));

void narrow(WidgetTester t, {double scale = 1}) {
  t.view.physicalSize = const Size(360 * 3, 800 * 3);
  t.view.devicePixelRatio = 3;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> openLibrary(WidgetTester t, FakeData data, {double scale = 1}) async {
  await pumpBrowse(t, const LibraryPage(), data: data, extra: [albumPlaysProvider.overrideWith((ref) async => {})]);
  narrow(t, scale: scale);
  await t.pump(const Duration(seconds: 1));
  await settle(t);
}

Future<void> chip(WidgetTester t, String label) => tapLibraryChip(t, label);

void main() {
  group('derived rows (pure)', () {
    test('albums with a downloaded song say "3 of 12 saved"', () {
      final rows = albumsWithSongs(
        [song('a', 'A'), song('b', 'B'), song('c', 'C'), song('d', 'D', albumId: 'al2', albumTitle: 'Night')],
        [savedAlbum('al1', 'Low Tide', count: 12)],
        verb: 'saved',
      );
      expect([for (final r in rows) r.note], ['3 of 12 saved', '1 saved']);
      expect(rows.last.entry.album!.title, 'Night');
    });

    test('songs with no album are left out', () {
      expect(albumsWithSongs([song('a', 'A', albumId: null)], const [], verb: 'saved'), isEmpty);
    });

    test('artists of songs: most songs first, "feat." left out, followed keep their entry', () {
      final rows = artistsOfSongs(
        [song('a', 'A'), song('b', 'B'), song('c', 'C', artistId: 'ar2', artist: 'Kelvin'), song('d', 'D', artistId: 'ar3', artist: 'Guest', featured: true)],
        [followed('ar2', 'Kelvin M')],
      );
      expect([for (final r in rows) r.entry.artist!.id], ['ar1', 'ar2']);
      expect(rows.first.note, '2 songs');
      expect(rows.last.entry.artist!.name, 'Kelvin M');
    });

    test('played artists are the fallback only when nothing else is there', () {
      const played = [RecentItem(contextType: ContextType.artist, contextId: 'ar9', title: 'Babalwa M', lastPlayedAt: 1)];
      expect(allLibraryArtists(followed: const [], songs: const [], played: played).single.note, 'Played');
      expect(allLibraryArtists(followed: [followed('ar2', 'K')], songs: const [], played: played).length, 1);
    });
  });

  for (final scale in [1.0, 1.3]) {
    group('Library at 360 dp, text x$scale', () {
      testWidgets('the type chips and the Filter chip sit on one line', (t) async {
        await openLibrary(t, _Data(), scale: scale);
        final type = t.getRect(find.text('Playlists').first);
        final filter = t.getRect(find.text('Filter'));
        expect((type.center.dy - filter.center.dy).abs(), lessThan(4));
        expect(find.text('Downloaded'), findsNothing); // the filters live in the dialog now
        expect(filter.right, lessThanOrEqualTo(360));
        expect(t.takeException(), isNull);
      });

      testWidgets('Filter opens a centred dialog and a pick lights the chip', (t) async {
        await openLibrary(t, _Data(), scale: scale);
        await t.tap(find.text('Filter'));
        await t.pump(const Duration(milliseconds: 500));
        expect(find.text('Downloaded'), findsOneWidget);
        expect(find.text('Local'), findsOneWidget);
        expect(find.text('Liked'), findsOneWidget);
        await t.tap(find.text('Liked'));
        await t.pump(const Duration(milliseconds: 500));
        await settle(t);
        expect(find.text('Downloaded'), findsNothing);
        expect(t.widget<SereneChip>(find.widgetWithText(SereneChip, 'Filter')).selected, isTrue);
        await t.tap(find.text('Filter'));
        await t.pump(const Duration(milliseconds: 500));
        await t.tap(find.text('Show everything'));
        await t.pump(const Duration(milliseconds: 500));
        await settle(t);
        expect(t.widget<SereneChip>(find.widgetWithText(SereneChip, 'Filter')).selected, isFalse);
      });

      testWidgets('Albums + Downloaded lists albums with a downloaded song', (t) async {
        final data = _Data(
          library: LibraryView(pinned: const [], items: [savedAlbum('al1', 'Low Tide', count: 12)]),
          downloadedSongs: [song('a', 'A'), song('b', 'B'), song('c', 'C')],
        );
        await openLibrary(t, data, scale: scale);
        await chip(t, 'Albums');
        await pickLibraryFilter(t, 'Downloaded');
        expect(find.textContaining('3 of 12 saved'), findsWidgets);
        expect(find.textContaining('No albums saved yet'), findsNothing);
      });

      testWidgets('Artists lists followed artists and the artists of your songs', (t) async {
        final data = _Data(
          library: LibraryView(pinned: const [], items: [followed('ar2', 'Kelvin Momo')]),
          likedSongs: [song('a', 'A')],
          downloadedSongs: [song('b', 'B', artistId: 'ar3', artist: 'Babalwa M')],
        );
        await openLibrary(t, data, scale: scale);
        await chip(t, 'Artists');
        expect(find.text('Kelvin Momo'), findsWidgets);
        expect(find.text('Mara Ellis'), findsWidgets);
        expect(find.text('Babalwa M'), findsWidgets);
        expect(find.textContaining('No artists followed yet'), findsNothing);
      });

      testWidgets('Artists with nothing saved falls back to the artists you played', (t) async {
        final data = _Data(
          recent: const [RecentItem(contextType: ContextType.artist, contextId: 'ar9', title: 'Babalwa M', lastPlayedAt: 1)],
          topArtists: const [RecentItem(contextType: ContextType.artist, contextId: 'ar9', title: 'Babalwa M', lastPlayedAt: 0)],
        );
        await openLibrary(t, data, scale: scale);
        await chip(t, 'Artists');
        expect(find.text('Babalwa M'), findsWidgets);
      });
    });
  }

  group('Home Albums and Artists', () {
    Future<void> openHome(WidgetTester t, _Data data, String chipLabel) async {
      await pumpBrowse(t, const HomePage(), data: data);
      await t.pump(const Duration(seconds: 1));
      await chip(t, chipLabel);
    }

    testWidgets('albums played from a playlist or Search still show (from the stats)', (t) async {
      final data = _Data(
        recent: [RecentItem(contextType: ContextType.playlist, contextId: 'p1', title: 'Night drive', lastPlayedAt: 5)],
        topAlbums: const [RecentItem(contextType: ContextType.album, contextId: 'al1', title: 'Low Tide', lastPlayedAt: 0)],
      );
      await openHome(t, data, 'Albums');
      expect(find.text('Low Tide'), findsWidgets);
      expect(find.text('No albums played yet.'), findsNothing);
    });

    testWidgets('artists: recent and most played together, no repeats, and still there if the stats fail', (t) async {
      final data = _Data(
        recent: const [RecentItem(contextType: ContextType.artist, contextId: 'ar9', title: 'Babalwa M', lastPlayedAt: 5)],
        topArtists: const [
          RecentItem(contextType: ContextType.artist, contextId: 'ar9', title: 'Babalwa M', lastPlayedAt: 0),
          RecentItem(contextType: ContextType.artist, contextId: 'ar2', title: 'Kelvin Momo', lastPlayedAt: 0),
        ],
      );
      await openHome(t, data, 'Artists');
      expect(find.text('Babalwa M'), findsWidgets);
      expect(find.text('Kelvin Momo'), findsWidgets);
      await pumpBrowse(t, const HomePage(), data: _Data(recent: data.recent, statsFail: true));
      await t.pump(const Duration(seconds: 1));
      await chip(t, 'Artists');
      expect(find.text('Babalwa M'), findsWidgets);
    });

    testWidgets('an artist whose picture is an album cover gets the stand-in, not the cover', (t) async {
      const cover = 'https://img.example/pisces.jpg';
      final data = _Data(
        topAlbums: const [RecentItem(contextType: ContextType.album, contextId: 'al1', title: 'Pisces', artworkUrl: cover, lastPlayedAt: 0)],
        topArtists: const [
          RecentItem(contextType: ContextType.artist, contextId: 'ar9', title: 'Babalwa M', artworkUrl: cover, lastPlayedAt: 0),
          RecentItem(contextType: ContextType.artist, contextId: 'ar2', title: 'Kelvin Momo', artworkUrl: 'https://img.example/kelvin.jpg', lastPlayedAt: 0),
        ],
      );
      await pumpBrowse(t, const HomePage(), data: data);
      final c = ProviderScope.containerOf(t.element(find.byType(HomePage)));
      final artists = await c.read(playedArtistsProvider.future);
      expect(artists.firstWhere((r) => r.contextId == 'ar9').artworkUrl, isNull);
      expect(artists.firstWhere((r) => r.contextId == 'ar2').artworkUrl, 'https://img.example/kelvin.jpg');
    });
  });

  testWidgets('a long Library list builds rows ahead of a fling and never swaps in a skeleton', (t) async {
    final items = [
      for (var i = 0; i < 300; i++) LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p$i', 'Playlist $i')),
    ];
    final data = _Data(library: LibraryView(pinned: const [], items: items));
    await openLibrary(t, data);
    final visible = t.getSize(find.byType(ListView).first).height;
    // Rows exist well past the bottom edge before any scroll: that is the cache extent.
    final lastRowTop = t.getTopLeft(find.byType(MediaRow).last).dy;
    expect(lastRowTop, greaterThan(visible));
    await t.fling(find.byType(ListView).first, const Offset(0, -3000), 8000);
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 16));
      expect(find.byType(SereneSkeleton), findsNothing);
      expect(find.byType(MediaRow), findsWidgets);
    }
    await t.pump(const Duration(seconds: 2));
  });
}
