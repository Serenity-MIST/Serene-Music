import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart';
import 'package:serene_music/ui/mobile/browse/helpers.dart';
import 'package:serene_music/ui/mobile/browse/playlist_cover.dart';

import 'fakes.dart';

/// Songs of a playlist with the given artwork links.
class _Songs extends FakeData {
  _Songs(this.urls);
  final List<String?> urls;
  @override
  Future<List<Track>> playlistTracks(String id) async => [
    for (var i = 0; i < urls.length; i++)
      Track(
        id: 't$i',
        title: 'Song $i',
        artists: const [],
        artistDisplay: 'Mara Ellis',
        durationMs: 1000,
        genres: const [],
        credits: const [],
        isLocal: false,
        artworkUrl: urls[i],
      ),
  ];
}

void main() {
  group('normaliseImageUrl: real link shapes', () {
    test('keeps good https links as they are', () {
      for (final u in [
        'https://i.ytimg.com/vi/abc123/hqdefault.jpg',
        'https://lh3.googleusercontent.com/abc=w120-h120-l90-rj',
        'https://i.scdn.co/image/ab67616d0000b273abcdef',
        'https://lastfm.freetls.fastly.net/i/u/300x300/abc.jpg',
      ]) {
        expect(normaliseImageUrl(u), u);
      }
    });

    test('http becomes https (Android blocks cleartext), also in capitals', () {
      expect(normaliseImageUrl('http://lastfm.freetls.fastly.net/i/u/300x300/abc.jpg'), 'https://lastfm.freetls.fastly.net/i/u/300x300/abc.jpg');
      expect(normaliseImageUrl('HTTP://Example.com/a.jpg'), 'https://Example.com/a.jpg');
    });

    test('protocol-relative links get https', () {
      expect(normaliseImageUrl('//i.scdn.co/image/x'), 'https://i.scdn.co/image/x');
    });

    test('stray spaces are trimmed and inner spaces encoded', () {
      expect(normaliseImageUrl('  https://i.scdn.co/image/x\n'), 'https://i.scdn.co/image/x');
      expect(normaliseImageUrl('https://example.com/my cover.jpg'), 'https://example.com/my%20cover.jpg');
    });

    test('files and paths stay; empty, blank and painted names are not pictures', () {
      expect(normaliseImageUrl('file:///sdcard/a.jpg'), 'file:///sdcard/a.jpg');
      expect(normaliseImageUrl('/sdcard/a.jpg'), '/sdcard/a.jpg');
      expect(normaliseImageUrl(null), isNull);
      expect(normaliseImageUrl(''), isNull);
      expect(normaliseImageUrl('   '), isNull);
      expect(normaliseImageUrl('cover://lantern'), isNull);
      expect(normaliseImageUrl('not a link'), isNull);
      expect(imageFor(''), isNull);
      expect(imageFor(' https://i.scdn.co/image/x '), isNotNull);
    });
  });

  group('playlist covers from imported playlists', () {
    const four = ['https://i.ytimg.com/vi/a/hq.jpg', 'https://i.ytimg.com/vi/b/hq.jpg', 'http://x.example/c.jpg', 'https://i.scdn.co/image/d'];

    testWidgets('an empty-string cover is no cover: the songs\' art draws the mosaic even when the core list is empty', (t) async {
      await pumpBrowse(
        t,
        const Center(child: PlaylistCover(id: 'p1', size: 100, coverUrl: '')),
        data: _Songs(four),
        // The core call is not available in tests, so the fallback from the songs is what runs.
      );
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsOneWidget);
    });

    testWidgets('the fallback keeps the first 4 distinct links and skips blanks and painted names', (t) async {
      late ProviderContainer c;
      await pumpBrowse(
        t,
        Consumer(builder: (context, ref, _) {
          c = ProviderScope.containerOf(context);
          return const SizedBox();
        }),
        data: _Songs(['', null, 'cover://x', ...four, four[0]]),
      );
      c.listen(playlistCoverUrlsProvider('p1'), (_, _) {});
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      final urls = c.read(playlistCoverUrlsProvider('p1')).value;
      expect(urls, ['https://i.ytimg.com/vi/a/hq.jpg', 'https://i.ytimg.com/vi/b/hq.jpg', 'https://x.example/c.jpg', 'https://i.scdn.co/image/d']);
    });

    testWidgets('a user-picked real image still wins over the songs', (t) async {
      await pumpBrowse(
        t,
        const Center(child: PlaylistCover(id: 'p1', size: 100, coverUrl: '/sdcard/mine.jpg')),
        data: _Songs(four),
      );
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsNothing);
    });

    testWidgets('a picked cover:// still wins over the songs', (t) async {
      await pumpBrowse(
        t,
        const Center(child: PlaylistCover(id: 'p1', size: 100, coverUrl: 'cover://lantern')),
        data: _Songs(four),
      );
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsNothing);
      expect(t.widget<CoverArt>(find.byType(CoverArt)).gradient, SereneCovers.lantern);
    });
  });
}
