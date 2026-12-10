// v1.0.0 U6 + U1: Search is ONE list (no sections), duplicates are merged, later results are
// added at the end without moving rows, and the Albums / Artists grids are two even columns.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/library_search.dart';
import 'package:serene_music/ui/mobile/browse/pages/search/grid.dart';
import 'package:serene_music/ui/mobile/browse/pages/search/merge.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

import 'fakes.dart';

class _StreamData extends FakeData {
  _StreamData();
  final controllers = <String, StreamController<SearchView>>{};
  @override
  Stream<SearchView> searchUpdates(String text) => (controllers[text] = StreamController<SearchView>()).stream;
}

const _sections = ['Top result', 'On this phone', 'In your library', 'More results', 'Other versions', 'Albums and playlists'];

Future<void> _pump(WidgetTester t, FakeData data, {double scale = 1.0, String query = 'drift', List<Override> extra = const []}) async {
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2; // 360 dp wide
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [browseDataProvider.overrideWithValue(data), ...pumpBrowseOverrides(), ...extra],
    child: MaterialApp(
      theme: sereneTheme(),
      builder: (context, child) => MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
      home: Scaffold(body: SearchPage(initialQuery: query)),
    ),
  ));
  await settle(t);
}


/// A filter chip by its label. The chip row is a lazy horizontal list, so a chip past the right
/// edge of a 360 dp screen is not built until the row is scrolled to it.
Future<Finder> _chip(WidgetTester t, String label) async {
  final chip = find.widgetWithText(SereneChip, label);
  if (chip.evaluate().isEmpty) {
    await t.scrollUntilVisible(chip, 80, scrollable: find.descendant(of: find.byKey(const ValueKey('search-chips')), matching: find.byType(Scrollable)).first);
    await settle(t);
  }
  return chip;
}
Album _album(String id, String title, {String? art, String artist = 'Babalwa M'}) =>
    Album(id: id, title: title, artists: const [], artistDisplay: artist, genres: const [], artworkUrl: art);


/// A song as a source reports it: a display line, its credits and its length.
Track _song(String id, String title, String display, {List<String>? credits, int? ms = 394000}) => Track(
      id: id,
      title: title,
      artists: [for (final c in credits ?? [display]) ArtistCredit(artistId: '', name: c, featured: false)],
      artistDisplay: display,
      durationMs: ms,
      genres: const [],
      credits: const [],
      isLocal: false,
    );

void _kuweTests() {
  group('the same song from two sources (Kuwe)', () {
    final a = _song('yt1', 'Kuwe', 'Kelvin Momo & Babalwa M', credits: ['Kelvin Momo', 'Babalwa M'], ms: 394000);

    test('feat. suffix, other artist order, a length 2.5 s away (across a 5 s bucket): one', () {
      final b = _song('bl1', 'Kuwe (feat. Babalwa M)', 'Babalwa M & Kelvin Momo', credits: ['Babalwa M & Kelvin Momo'], ms: 396500);
      expect(sameSong(a, b), isTrue);
      expect([for (final t in (newTrackList()..addAll([a, b])).items) t.id], ['yt1']);
    });

    test('" - Original Mix", a comma credit line, exactly 3 s away: one', () {
      final b = _song('bl2', 'Kuwe - Original Mix', 'Kelvin Momo, Babalwa M', ms: 391000);
      expect(sameSong(a, b), isTrue);
    });

    test('ft. and featuring forms of the title', () {
      expect(songTitleKey('Kuwe ft. Babalwa M'), 'kuwe');
      expect(songTitleKey('Kuwe featuring Babalwa M'), 'kuwe');
      expect(songTitleKey('Kuwe [Feat. Babalwa M]'), 'kuwe');
      expect(songTitleKey('Kuwe (Radio Edit)'), 'kuwe');
      expect(songTitleKey('Kuwe (Live)'), 'kuwe live'); // another version stays another song
    });

    test('not the same: 4 s apart, no shared artist, or another version', () {
      expect(sameSong(a, _song('x1', 'Kuwe', 'Kelvin Momo & Babalwa M', ms: 398500)), isFalse);
      expect(sameSong(a, _song('x2', 'Kuwe', 'Someone Else')), isFalse);
      expect(sameSong(a, _song('x3', 'Kuwe (Live)', 'Kelvin Momo & Babalwa M')), isFalse);
    });

    test('artist sets ignore order and split on & , x feat', () {
      expect(songArtistSet(_song('s', 't', 'Kelvin Momo x Babalwa M feat. Stixx')), {'kelvin momo', 'babalwa m', 'stixx'});
    });

    testWidgets('on the page: two Kuwe rows from two sources show once', (t) async {
      final data = FakeData(
        searchResult: SearchView(tracks: [
          _song('y', 'Kuwe', 'Kelvin Momo & Babalwa M', credits: ['Kelvin Momo', 'Babalwa M']),
          _song('z', 'Kuwe (feat. Babalwa M)', 'Babalwa M & Kelvin Momo', ms: 396000),
          _song('o', 'Sukakude', 'Kelvin Momo, Babalwa M'),
        ]),
      );
      await _pump(t, data, query: 'babalwa');
      expect(find.text('Kuwe'), findsOneWidget);
      expect(find.text('Kuwe (feat. Babalwa M)'), findsNothing);
      expect(find.text('Sukakude'), findsOneWidget);
    });
  });
}

void _subtitleTests() {
  group('song row subtitle', () {
    testWidgets('just the artists: no match reason, no "Song", a real version tag after a dot', (t) async {
      LibraryHit hit(Track tr, SearchMatchField f) => LibraryHit(track: tr, matchedIn: f, score: 0.9);
      final data = FakeData(
        searchResult: SearchView(
          tracks: [
            _song('o1', 'Online Song', 'Kelvin Momo, Babalwa M'),
            _song('o2', 'Demo Song (Original Demo Version)', 'Eminem', ms: 250000),
          ],
          versions: [_song('v1', 'Online Song (Slowed)', 'Kelvin Momo', ms: 300000)],
        ),
      );
      await _pump(t, data, query: 'babalwa', extra: [
        librarySearchFnProvider.overrideWithValue((q) async => [
              hit(_song('l1', 'By Artist Song', 'Babalwa M', ms: 200000), SearchMatchField.artist),
              hit(_song('l2', 'Title Song', 'Babalwa M', ms: 210000), SearchMatchField.title),
              hit(_song('l3', 'Lyric Song', 'Babalwa M', ms: 220000), SearchMatchField.lyrics),
            ]),
        creditSearchFnProvider.overrideWithValue((q) async => const <Track>[]),
      ]);
      for (final w in ['by the artist', 'in the title', 'in lyrics', 'in the credits', 'in the album', 'in the file name', 'Song ·']) {
        expect(find.textContaining(w), findsNothing, reason: w);
      }
      expect(find.text('Kelvin Momo, Babalwa M'), findsOneWidget);
      expect(find.text('Babalwa M'), findsNWidgets(3)); // the three library rows
      expect(find.text('Kelvin Momo · Slowed'), findsOneWidget);
      expect(find.text('Eminem · Original Demo Version'), findsOneWidget);
    });

    test('songSubtitle', () {
      expect(songSubtitle(_song('a', 'Lose Yourself', 'Eminem')), 'Eminem');
      expect(songSubtitle(_song('b', 'Lose Yourself - Live', 'Eminem')), 'Eminem · Live');
    });
  });
}

void main() {
  _kuweTests();
  _subtitleTests();
  group('merging', () {
    test('songs: same id, or same title + artist + rounded length, are one', () {
      final l = newTrackList()
        ..addAll([track('a', 'Izono'), track('a', 'Izono'), track('b', 'IZONO!'), track('c', 'Izono (Live)'), track('d', 'Izono', artist: 'Other')]);
      expect([for (final t in l.items) t.id], ['a', 'c', 'd']);
    });

    test('albums: title + artist merge across sources, and the one with art wins in place', () {
      final l = newAlbumList()
        ..addAll([_album('x1', 'Acquiesce'), _album('y', 'Pisces'), _album('x2', 'Acquiesce - Single', art: 'https://a/b.jpg')]);
      expect([for (final a in l.items) a.title], ['Acquiesce - Single', 'Pisces']);
      expect(l.items.first.artworkUrl, isNotNull);
    });

    test('artists: matched by normalised name, shown once', () {
      final l = newArtistList()
        ..addAll([
          const Artist(id: '1', name: 'Babalwa M', genres: []),
          const Artist(id: '2', name: 'babalwa  m', genres: [], artworkUrl: 'https://a/b.jpg'),
          const Artist(id: '3', name: 'Babalwa G', genres: []),
        ]);
      expect(l.items.length, 2);
      expect(l.items.first.artworkUrl, isNotNull);
    });
  });

  group('one list', () {
    testWidgets('no section headers anywhere, whatever arrives', (t) async {
      final data = FakeData(
        searchResult: SearchView(
          tracks: [track('t1', 'Drift Line'), track('t2', 'Green Hour')],
          versions: [track('v1', 'Drift Line (Remix)')],
          albums: [album('al1', 'Low Tide')],
          artists: const [Artist(id: 'ar1', name: 'Mara Ellis', genres: [])],
        ),
      );
      await _pump(t, data);
      for (final s in _sections) {
        expect(find.text(s), findsNothing, reason: s);
      }
      expect(find.byType(SectionHeader), findsNothing);
      expect(find.text('Drift Line'), findsOneWidget);
      expect(find.text('Drift Line (Remix)'), findsOneWidget);
      expect(find.text('Low Tide'), findsOneWidget);
    });

    testWidgets('duplicates from two sources show once', (t) async {
      final data = FakeData(
        searchResult: SearchView(
          tracks: [track('s1', 'Same Song'), track('s2', 'Same Song'), track('s3', 'Other Song')],
          albums: [_album('a1', 'Acquiesce', artist: 'Someone'), _album('a2', 'Acquiesce', artist: 'Someone')],
          artists: const [Artist(id: 'x1', name: 'Babalwa M', genres: []), Artist(id: 'x2', name: 'babalwa m', genres: [])],
        ),
      );
      await _pump(t, data);
      expect(find.text('Same Song'), findsOneWidget);
      expect(find.text('Acquiesce'), findsOneWidget);
      expect(find.text('Babalwa M'), findsOneWidget);
    });

    testWidgets('a later update is added at the end; rows on screen do not move', (t) async {
      final data = _StreamData();
      await _pump(t, data);
      final c = data.controllers['drift']!;
      c.add(SearchView(tracks: [track('t1', 'First Drift'), track('t2', 'Second Drift')], pending: const ['p'], done: false));
      await settle(t);
      expect(find.text('Searching online…'), findsOneWidget);
      final a = t.getTopLeft(find.text('First Drift'));
      final b = t.getTopLeft(find.text('Second Drift'));
      // The core re-ranks: the new song comes first in its list, and an album appears.
      c.add(SearchView(
        tracks: [track('t3', 'Third Drift'), track('t2', 'Second Drift'), track('t1', 'First Drift')],
        albums: [album('al1', 'Low Tide')],
        pending: const [],
        done: true,
      ));
      await settle(t);
      expect(t.getTopLeft(find.text('First Drift')), a);
      expect(t.getTopLeft(find.text('Second Drift')), b);
      expect(t.getTopLeft(find.text('Third Drift')).dy, greaterThan(b.dy));
      expect(t.getTopLeft(find.text('Low Tide')).dy, greaterThan(t.getTopLeft(find.text('Third Drift')).dy));
      expect(find.text('Searching online…'), findsNothing);
    });

    testWidgets('the failed-source pill and the filter chips stay', (t) async {
      final data = FakeData(searchResult: SearchView(tracks: [track('t1', 'Drift Line')], failedSources: const ['Serene DLP']));
      await _pump(t, data);
      expect(find.text('Couldn’t reach Serene DLP · Try again'), findsOneWidget);
      for (final l in ['All', 'Songs', 'Albums', 'Artists', 'Playlists']) {
        expect(await _chip(t, l), findsOneWidget);
      }
    });
  });

  group('grids at 360 dp', () {
    final albums = [for (var i = 0; i < 5; i++) _album('a$i', i == 0 ? 'A very long album title that has to be cut with dots' : 'Album $i')];
    final artists = [for (var i = 0; i < 5; i++) Artist(id: 'r$i', name: i == 0 ? 'An artist with a really long name indeed' : 'Artist name $i', genres: const [])];
    for (final scale in [1.0, 1.3]) {
      for (final (chip, kind) in [('Albums', 'album'), ('Artists', 'artist')]) {
        testWidgets('$chip: two even columns, 16 dp sides and gaps, no overflow at ${scale}x', (t) async {
          final data = FakeData(searchResult: SearchView(albums: albums, artists: artists));
          await _pump(t, data, scale: scale);
          await t.tap(await _chip(t, chip));
          await settle(t);
          final cells = find.byType(SearchGridCell);
          expect(cells, findsWidgets);
          final a = t.getRect(cells.at(0));
          final b = t.getRect(cells.at(1));
          expect(a.left, closeTo(16, 0.5));
          expect(b.right, closeTo(344, 0.5));
          expect(b.left - a.right, closeTo(16, 0.5));
          expect(a.width, closeTo(b.width, 0.5), reason: 'even columns');
          expect(a.width, greaterThan(140));
          // The third one starts a new row, under the first.
          final c = t.getRect(cells.at(2));
          expect(c.left, closeTo(a.left, 0.5));
          expect(c.top, greaterThan(a.top));
          // The cover fills the column; one line of title.
          final cover = find.descendant(of: cells.at(0), matching: find.byKey(const ValueKey('search-grid-cover')));
          expect(t.getSize(cover.first).width, closeTo(a.width, 0.5));
          expect(t.getSize(cover.first).height, closeTo(a.width, 0.5));
          expect(find.text(kind == 'artist' ? 'Artist' : 'Babalwa M'), findsWidgets);
          expect(t.takeException(), isNull);
        });
      }
    }
  });
}
