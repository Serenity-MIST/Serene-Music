// Artist taps always open a page: from a song row, Search, Library and the album page,
// including songs whose artist has no id and ids Core does not know.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart' show TopResultCard;
import 'package:serene_music/ui/mobile/browse/feature_providers.dart' show albumPlaysProvider;
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/nav.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';
import 'package:serene_music/ui/mobile/browse/widgets.dart';

import 'fakes.dart';

const mara = Artist(id: 'ar1', name: 'Mara Ellis', genres: []);

Track credited(String id, String title, {String artistId = 'ar1', String name = 'Mara Ellis'}) => Track(
  id: id,
  title: title,
  artists: [ArtistCredit(artistId: artistId, name: name, featured: false)],
  artistDisplay: name,
  albumId: 'al1',
  albumTitle: 'Low Tide',
  durationMs: 228000,
  genres: const [],
  credits: const [],
  isLocal: false,
);

/// Core knows only 'ar1'; any other id gives no page, like an unknown or plugin id.
class _Data extends FakeData {
  _Data({super.tracks, super.searchResult, super.library, List<Track>? top}) : _top = top;
  final List<Track>? _top;
  final asked = <String>[];
  @override
  Future<ArtistPage?> artistPage(String id) async {
    asked.add(id);
    if (id != 'ar1') return null;
    return ArtistPage(artist: mara, topTracks: _top ?? tracks, albums: [album('al1', 'Low Tide')], similar: const [], following: false);
  }
}

Future<void> open(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(seconds: 1));
  await settle(t);
}

void expectSongsAndAlbums() {
  expect(find.byType(ArtistPageView), findsOneWidget);
  expect(find.text('Popular'), findsOneWidget);
  expect(find.text('Albums'), findsOneWidget);
}

void main() {
  final songs = [credited('t1', 'First Light'), credited('t2', 'Slow Tide')];

  testWidgets('a song row artist opens the artist page with songs and albums', (t) async {
    await pumpBrowse(
      t,
      Builder(builder: (c) => BrowseTrackRow(track: songs.first, onPlay: () {})),
      data: _Data(tracks: songs),
    );
    await t.tap(find.text('Mara Ellis').first);
    await open(t);
    expectSongsAndAlbums();
  });

  testWidgets('a song with no artist id still has a tappable artist and opens a page', (t) async {
    final noId = credited('t3', 'Loose Song', artistId: '');
    final data = _Data(tracks: songs, searchResult: SearchView(tracks: [...songs, noId], albums: [album('al1', 'Low Tide')], artists: const [mara]));
    await pumpBrowse(t, Builder(builder: (c) => BrowseTrackRow(track: noId, onPlay: () {})), data: data);
    await t.tap(find.text('Mara Ellis').first);
    await open(t);
    expectSongsAndAlbums();
  });

  testWidgets('openTrackArtist with only a name finds the songs Core has for that name', (t) async {
    final noId = credited('t3', 'Loose Song', artistId: '');
    final data = _Data(searchResult: SearchView(tracks: [noId, credited('t9', 'Other', name: 'Someone Else')]));
    await pumpBrowse(t, Builder(builder: (c) => TextButton(onPressed: () => openTrackArtist(c, noId), child: const Text('go'))), data: data);
    await t.tap(find.text('go'));
    await open(t);
    expect(find.byType(ArtistPageView), findsOneWidget);
    expect(find.text('Popular'), findsOneWidget);
    expect(find.text('Loose Song'), findsOneWidget);
    expect(find.text('Other'), findsNothing);
    expect(find.text('Follow'), findsOneWidget);
  });

  testWidgets('an unknown id falls back to the artist of that name', (t) async {
    final data = _Data(tracks: songs, searchResult: SearchView(artists: const [mara]));
    await pumpBrowse(t, const ArtistPageView('plugin:ghost', name: 'Mara Ellis'), data: data);
    await open(t);
    expectSongsAndAlbums();
    expect(data.asked, ['plugin:ghost', 'ar1']);
  });

  testWidgets('an empty id and no name shows a calm empty page, not a blank one', (t) async {
    await pumpBrowse(t, const ArtistPageView(''), data: _Data());
    await open(t);
    expect(find.text('Artist not found'), findsOneWidget);
  });

  testWidgets('nothing found for a known name shows that name with a message', (t) async {
    await pumpBrowse(t, const ArtistPageView('ghost', name: 'Nobody'), data: _Data());
    await open(t);
    expect(find.text('Nobody'), findsOneWidget);
    expect(find.text('No songs or albums found for this artist yet.'), findsOneWidget);
  });

  testWidgets('Search: tapping the artist result opens the page', (t) async {
    final data = _Data(tracks: songs, searchResult: SearchView(tracks: songs, albums: [album('al1', 'Low Tide')], artists: const [mara]));
    await pumpBrowse(t, const SearchPage(), data: data);
    await t.enterText(find.byType(TextField), 'mara ellis');
    await t.pump(const Duration(milliseconds: 500));
    await settle(t);
    await t.tap(find.byType(TopResultCard));
    await open(t);
    expectSongsAndAlbums();
  });

  testWidgets('Library: tapping an artist opens the page', (t) async {
    final data = _Data(
      top: songs,
      library: const LibraryView(pinned: [], items: [LibraryEntry(kind: LibraryEntryKind.artist, count: 1, artist: mara)]),
    );
    await pumpBrowse(t, const LibraryPage(), data: data, extra: [albumPlaysProvider.overrideWith((ref) async => {})]);
    await t.pump(const Duration(seconds: 1));
    await t.ensureVisible(find.text('Artists').first);
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Artists').first);
    await settle(t);
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.text('Mara Ellis').first);
    await open(t);
    expectSongsAndAlbums();
  });
}
