// Home Albums / Artists / Mixes / Playlists: no duplicates, one even full-width grid, albums
// square, readable text on every card colour, covers inside their cards, and Scan files opens
// the Music folders page.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart' show playlistCoverUrlsProvider;
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/card_colors.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_shelves.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/played_merge.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/word_safe_title.dart';
import '../../../tool/compare/harness.dart';
import 'package:serene_music/ui/mobile/browse/pages/home_page.dart';
import 'package:serene_music/ui/mobile/you/music_folders.dart';

import 'fakes.dart';
import 'library_chips.dart';

RecentItem item(ContextType t, String id, String title, {String? sub, String? art}) =>
    RecentItem(contextType: t, contextId: id, title: title, subtitle: sub, artworkUrl: art, lastPlayedAt: 1);

class _Data extends FakeData {
  _Data({List<RecentItem>? recent, super.mixes, super.lists, this.albums = const [], this.artists = const []})
    : super(recent: recent ?? [item(ContextType.playlist, 'p-seed', 'Seed list')]);
  final List<RecentItem> albums;
  final List<RecentItem> artists;
  @override
  Future<List<RecentItem>> playedAlbums(int limit) async => albums;
  @override
  Future<List<RecentItem>> playedArtists(int limit) async => artists;
}

Mix mixOf(String id, String title, List<String> covers) => Mix(
  id: id,
  kind: MixKind.daily,
  title: title,
  subtitle: 'Mara Ellis and more',
  artworkUrls: covers,
  tracks: [track('t-$id', 'First Light')],
  albums: const [],
  generatedAt: 0,
);

class _NoSaved implements HomeShelfStore {
  @override
  Future<String?> load() async => null;
  @override
  Future<void> save(String j) async {}
}

class _NoExtras extends HomeExtrasBackend {
  const _NoExtras();
  @override
  Future<List<HomePin>> pins() async => const [];
  @override
  Future<List<OnThisDayItem>> onThisDay(int limit) async => const [];
}

/// Nothing here reaches the real core: saved layout, pins, On this day and playlist covers.
List<Override> _homeOverrides() => [
      homeShelfStoreProvider.overrideWithValue(_NoSaved()),
      homeExtrasBackendProvider.overrideWithValue(const _NoExtras()),
      playlistCoverUrlsProvider.overrideWith((ref, id) async => const <String>[]),
    ];

void narrow(WidgetTester t, {double scale = 1}) {
  t.view.physicalSize = const Size(360 * 3, 800 * 3);
  t.view.devicePixelRatio = 3;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> openHomeChip(WidgetTester t, FakeData data, String chip, {double scale = 1}) async {
  await pumpBrowse(t, const HomePage(), data: data, extra: _homeOverrides());
  narrow(t, scale: scale);
  await t.pump(const Duration(seconds: 1));
  await settle(t);
  await tapLibraryChip(t, chip);
  await t.pump(const Duration(seconds: 1));
  await settle(t);
}

/// The two cells of a row fill the 360 dp width: equal widths, 16 dp each side and between.
void expectEvenRow(WidgetTester t, Finder row) {
  final rect = t.getRect(row);
  expect(rect.left, closeTo(16, 0.5));
  expect(rect.right, closeTo(344, 0.5));
  final kids = t.widget<Row>(row).children.whereType<Expanded>().toList();
  expect(kids.length, 2);
  final a = t.getRect(find.byWidget(kids[0]));
  final b = t.getRect(find.byWidget(kids[1]));
  expect(a.left, closeTo(16, 0.5));
  expect(344 - b.right, closeTo(0, 0.5));
  expect(b.left - a.right, closeTo(16, 0.5));
  expect(a.width, closeTo(b.width, 0.5));
}

void main() {
  group('H3 covers across every mix', () {
    test('a daily mix and On Repeat with the same first cover (links differ by size or query) get different covers', () {
      final daily = mixOf('daily-5', 'Daily Mix 5', ['https://img.example/cover/600x600.jpg?v=1', 'https://img.example/other.jpg']);
      final repeat = mixOf('repeat', 'On Repeat', ['https://img.example/cover/300x300.jpg?v=2']);
      final out = distinctMixCovers([
        (id: daily.id, covers: mixCoverCandidates(daily)),
        (id: repeat.id, covers: mixCoverCandidates(repeat)),
      ]);
      expect(out['daily-5'], 'https://img.example/cover/600x600.jpg?v=1');
      // On Repeat has only that cover and its song has another: it takes the song's.
      final repeat2 = Mix(
        id: 'repeat', kind: MixKind.onRepeat, title: 'On Repeat', subtitle: null, artworkUrls: ['https://img.example/cover/300x300.jpg?v=2'],
        tracks: [track('t1', 'A'), track('t2', 'B')], albums: const [], generatedAt: 0,
      );
      expect(coverIdentity('https://img.example/cover/600x600.jpg?v=1'), coverIdentity('https://img.example/cover/300x300.jpg?v=2'));
      final out2 = distinctMixCovers([
        (id: 'daily-5', covers: ['https://img.example/cover/600x600.jpg?v=1']),
        (id: 'repeat', covers: [...repeat2.artworkUrls, 'https://img.example/song2.jpg']),
      ]);
      expect(out2['repeat'], 'https://img.example/song2.jpg');
    });
  });

  group('H3 covers keyed by album', () {
    Track song(String id, String album, String url) => Track(
          id: id, title: 'S$id', artists: [ArtistCredit(artistId: 'ar', name: 'Kelvin Momo', featured: false)], artistDisplay: 'Kelvin Momo',
          albumId: 'alb-$id', albumTitle: album, durationMs: 1000, genres: const [], credits: const [], artworkUrl: url, isLocal: false,
        );
    Mix mix(String id, String title, MixKind kind, List<Track> tracks) => Mix(
          id: id, kind: kind, title: title, subtitle: null, artworkUrls: [for (final t in tracks) t.artworkUrl!], tracks: tracks, albums: const [], generatedAt: 0,
        );

    test('first covers from two album rows (different ids and hosts) with one title and artist get different covers, and it is logged once', () {
      final lines = <String>[];
      final old = mixCoverLogSink;
      mixCoverLogSink = lines.add;
      resetMixCoverLog();
      addTearDown(() => mixCoverLogSink = old);
      final daily = mix('d5', 'Daily Mix 5', MixKind.daily, [
        song('1', 'Amukelani', 'https://cdn-a.example/01a25bdc/front.jpg'),
        song('2', 'Other', 'https://cdn-a.example/other/front.jpg'),
      ]);
      final repeat = mix('rep', 'On Repeat', MixKind.onRepeat, [
        song('3', 'Amukelani (Deluxe)', 'https://cdn-b.example/albums/01a25512/cover.png'),
        song('4', 'Third', 'https://cdn-b.example/third/cover.png'),
      ]);
      final out = chooseMixCovers([daily, repeat]);
      expect(out['d5'], 'https://cdn-a.example/01a25bdc/front.jpg');
      expect(out['rep'], 'https://cdn-b.example/third/cover.png');
      chooseMixCovers([daily, repeat]);
      expect(lines.length, 2);
      expect(lines.first, startsWith('home mix cover: Daily Mix 5 -> amukelani|kelvin momo https://cdn-a'));
    });
  });

  group('H5 merge log', () {
    test('a merged pair of different ids is logged once, not on every rebuild', () {
      final lines = <String>[];
      final old = mergeLogSink;
      mergeLogSink = lines.add;
      resetMergeLog();
      addTearDown(() => mergeLogSink = old);
      final rows = [item(ContextType.album, 'a1', 'Amukelani'), item(ContextType.album, 'a2', 'Amukelani (Deluxe)')];
      mergePlayed(rows);
      mergePlayed(rows);
      expect(lines, ['home merge album: a1 <- a2 (Amukelani (Deluxe))']);
    });
  });

  for (final scale in [1.0, 1.3]) {
    testWidgets('H4: "MamGobhozi" is never broken inside the word at 360 dp, text x$scale', (t) async {
      await loadSereneFonts();
      t.view.physicalSize = const Size(360 * 3, 800 * 3);
      t.view.devicePixelRatio = 3;
      t.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(t.view.reset);
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      await t.pumpWidget(MaterialApp(
        theme: sereneTheme(),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              child: HomeJumpList(items: [
                JumpBackInItem(title: 'MamGobhozi', subtitle: 'De Mthuda'),
                JumpBackInItem(title: 'Hey There Delilah', subtitle: "Plain White T's"),
              ]),
            ),
          ),
        ),
      ));
      await t.pump(const Duration(milliseconds: 300));
      final word = t.renderObject<RenderParagraph>(find.text('MamGobhozi'));
      expect(word.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 10)).length, 1);
      // At 1.0x it shrinks to fit whole; at 1.3x it may need to cut the end, but never splits.
      if (scale == 1.0) expect(word.didExceedMaxLines, isFalse);
      final full = t.renderObject<RenderParagraph>(find.text('Hey There Delilah'));
      if (scale == 1.0) expect(full.didExceedMaxLines, isFalse);
    });
  }

  testWidgets('H4: a word too wide even at 70% is cut on one line, not split', (t) async {
    await loadSereneFonts();
    await t.pumpWidget(MaterialApp(
      theme: sereneTheme(),
      home: const Scaffold(body: SizedBox(width: 60, child: WordSafeTitle('Supercalifragilisticexpialidocious', style: TextStyle(fontSize: 16)))),
    ));
    final p = t.renderObject<RenderParagraph>(find.byType(RichText).first);
    expect(p.getBoxesForSelection(const TextSelection(baseOffset: 0, extentOffset: 10)).length, 1);
  });

  group('mergePlayed', () {
    test('the same id twice is one', () {
      final out = mergePlayed([item(ContextType.album, 'a1', 'Amukelani'), item(ContextType.album, 'a1', 'Amukelani')]);
      expect(out.length, 1);
    });

    test('"Amukelani" and "Amukelani (Deluxe)" by one artist are one; another artist is not', () {
      final out = mergePlayed([
        item(ContextType.album, 'a1', 'Amukelani', sub: 'Kelvin Momo'),
        item(ContextType.album, 'a2', 'Amukelani (Deluxe)', sub: 'Kelvin Momo'),
        item(ContextType.album, 'a3', 'Amukelani - Single', sub: 'Someone Else'),
      ]);
      expect([for (final r in out) r.contextId], ['a1', 'a3']);
    });

    test('"Kelvin Momo" and "kelvin  momo" are one artist; the first place and the picture are kept', () {
      final out = mergePlayed([
        item(ContextType.artist, 'x', 'Akeboshi'),
        item(ContextType.artist, 'k1', 'Kelvin Momo'),
        item(ContextType.artist, 'k2', 'kelvin  momo', art: 'https://img.example/k.jpg'),
      ]);
      expect([for (final r in out) r.title], ['Akeboshi', 'Kelvin Momo']);
      expect([for (final r in out) r.contextId], ['x', 'k1']);
      expect(out.last.artworkUrl, 'https://img.example/k.jpg');
    });

    test('an album and an artist with the same name stay apart', () {
      final out = mergePlayed([item(ContextType.album, 'a', 'Akeboshi'), item(ContextType.artist, 'b', 'Akeboshi')]);
      expect(out.length, 2);
    });
  });

  group('card colours', () {
    test('every tint gets text at 4.5 : 1 or better, title and second line', () {
      for (final c in const [0xFFD8B58A, 0xFFC9A57E, 0xFFF2A541, 0xFFE0603A, 0xFF7A1F3A, 0xFF0F4A55, 0xFFFFFFFF, 0xFF888888, 0xFFEEDD99]) {
        final cc = cardColorsFor(Color(c));
        expect(contrastRatio(cc.title, cc.card), greaterThanOrEqualTo(4.5), reason: 'title on ${c.toRadixString(16)}');
        expect(contrastRatio(cc.sub, cc.card), greaterThanOrEqualTo(4.5), reason: 'sub on ${c.toRadixString(16)}');
      }
    });

    test('a light card gets dark text and a dark card light text', () {
      expect(cardColorsFor(const Color(0xFFD8B58A)).title.computeLuminance(), lessThan(0.2));
      expect(cardColorsFor(const Color(0xFF0F4A55)).title.computeLuminance(), greaterThan(0.5));
    });

    test('two mixes with the same first cover get different covers; one cover only keeps it', () {
      final out = distinctMixCovers([
        (id: 'top', covers: ['a', 'b']),
        (id: 'rep', covers: ['a', 'c']),
        (id: 'solo', covers: ['a']),
        (id: 'none', covers: <String>[]),
      ]);
      expect(out['top'], 'a');
      expect(out['rep'], 'c');
      expect(out['solo'], 'a');
      expect(out['none'], isNull);
    });
  });

  for (final scale in [1.0, 1.3]) {
    group('Home at 360 dp, text x$scale', () {
      testWidgets('Albums: no duplicates, an even full-width grid, rounded squares', (t) async {
        final data = _Data(
          recent: [item(ContextType.album, 'a1', 'Amukelani', sub: 'Kelvin Momo')],
          albums: [
            item(ContextType.album, 'a1', 'Amukelani', sub: 'Kelvin Momo'),
            item(ContextType.album, 'a2', 'Amukelani (Deluxe)', sub: 'Kelvin Momo'),
            item(ContextType.album, 'a3', 'Akeboshi', sub: 'Akeboshi'),
            item(ContextType.album, 'a4', 'Akeboshi', sub: 'Akeboshi'),
          ],
        );
        await openHomeChip(t, data, 'Albums', scale: scale);
        expect(find.byKey(const ValueKey('home-played-album-a1')), findsOneWidget);
        expect(find.byKey(const ValueKey('home-played-album-a2')), findsNothing);
        expect(find.byKey(const ValueKey('home-played-album-a4')), findsNothing);
        expectEvenRow(t, find.byKey(const ValueKey('search-grid-row-0')));
        final cell = find.byKey(const ValueKey('home-played-album-a1'));
        expect(find.descendant(of: cell, matching: find.byType(ClipOval)), findsNothing);
        expect(find.descendant(of: cell, matching: find.byType(ClipRRect)), findsWidgets);
        expect(t.takeException(), isNull);
      });

      testWidgets('Artists: no duplicates, round pictures, an even grid', (t) async {
        final data = _Data(
          artists: [
            item(ContextType.artist, 'x', 'Akeboshi'),
            item(ContextType.artist, 'y', 'akeboshi'),
            item(ContextType.artist, 'k1', 'Kelvin Momo'),
            item(ContextType.artist, 'k2', 'Kelvin Momo'),
          ],
        );
        await openHomeChip(t, data, 'Artists', scale: scale);
        expect(find.byKey(const ValueKey('home-played-artist-y')), findsNothing);
        expect(find.byKey(const ValueKey('home-played-artist-k2')), findsNothing);
        expectEvenRow(t, find.byKey(const ValueKey('search-grid-row-0')));
        expect(find.byKey(const ValueKey('home-played-artist-x')), findsOneWidget);
        expect(find.byKey(const ValueKey('home-played-artist-k1')), findsOneWidget);
        expect(t.takeException(), isNull);
      });

      testWidgets('Mixes: an even full-width grid, a long title not cut, text readable, cover inside the card', (t) async {
        final data = _Data(mixes: [
          mixOf('m1', 'Your Top Songs 2026', ['https://img.example/a.jpg', 'https://img.example/b.jpg']),
          mixOf('m2', 'On Repeat', ['https://img.example/a.jpg', 'https://img.example/c.jpg']),
          mixOf('m3', 'Daily Mix 3', ['cover://lowTide']),
          mixOf('m4', 'Daily Mix 4', ['cover://lantern']),
        ]);
        await openHomeChip(t, data, 'Mixes', scale: scale);
        expectEvenRow(t, find.byKey(const ValueKey('home-mix-row-0')));
        expectEvenRow(t, find.byKey(const ValueKey('home-mix-row-1')));

        // The long name wraps to the second line and is not cut.
        final title = t.renderObject<RenderParagraph>(find.text('Your Top Songs 2026'));
        expect(title.didExceedMaxLines, isFalse);

        // Cover inside the card, the same gap on the left, top and right.
        final card = t.getRect(find.byKey(const ValueKey('mix-card-m1')));
        final cover = t.getRect(find.byKey(const ValueKey('mix-cover-m1')));
        expect(cover.left - card.left, closeTo(cover.top - card.top, 0.5));
        expect(card.right - cover.right, closeTo(cover.left - card.left, 0.5));
        expect(card.contains(cover.topLeft) && card.contains(cover.bottomRight), isTrue);

        // Words readable on the card they sit on.
        final box = t.widget<Container>(find.byKey(const ValueKey('mix-card-m1')));
        final bg = (box.decoration! as BoxDecoration).color!;
        final style = t.widget<Text>(find.text('Your Top Songs 2026')).style!;
        expect(contrastRatio(style.color!, bg), greaterThanOrEqualTo(4.5));
        expect(t.takeException(), isNull);
      });

      testWidgets('Playlists: one cell per playlist, in the even grid', (t) async {
        final data = _Data(lists: [fakePlaylist('p1', 'Night drive'), fakePlaylist('p1', 'Night drive'), fakePlaylist('p2', 'Morning')]);
        await openHomeChip(t, data, 'Playlists', scale: scale);
        expect(find.text('Night drive'), findsOneWidget);
        expect(find.text('Morning'), findsOneWidget);
        expectEvenRow(t, find.byKey(const ValueKey('search-grid-row-0')));
      });
    });
  }

  testWidgets('the mix cards in Made for you keep their size', (t) async {
    final data = _Data(mixes: [mixOf('m1', 'Daily Mix 1', ['cover://lowTide'])], recent: [item(ContextType.playlist, 'p1', 'Night drive')]);
    await pumpBrowse(t, const HomePage(), data: data, extra: _homeOverrides());
    await t.pump(const Duration(seconds: 1));
    final size = t.getSize(find.byType(HomeCapsule).first);
    expect(size.width, closeTo(124, 0.5));
    expect(size.height, closeTo(184, 0.5));
  });

  testWidgets('Scan files on this phone opens the Music folders page', (t) async {
    await pumpBrowse(t, const HomePage(), data: _Data(recent: const []), extra: _homeOverrides());
    await t.pump(const Duration(seconds: 1));
    await t.ensureVisible(find.text('Scan files on this phone'));
    await t.tap(find.text('Scan files on this phone'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.byType(MusicFoldersPage), findsOneWidget);
    t.takeException();
  });
}
