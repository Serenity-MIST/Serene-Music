import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/actions.dart';
import 'package:serene_music/ui/mobile/browse/add_to_playlist_checks.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart';
import 'package:serene_music/ui/mobile/browse/origin_line.dart';
import 'package:serene_music/ui/mobile/browse/playlist_cover.dart';

import 'fakes.dart';

class _Data extends FakeData {
  _Data({super.lists});
  final added = <String>[];
  @override
  Future<void> addToPlaylist(String playlistId, List<String> trackIds) async => added.add('$playlistId:$trackIds');
}

Future<void> _pump(WidgetTester tester, Widget body, {List<Override> extra = const [], FakeData? data}) =>
    pumpBrowse(tester, Center(child: body), data: data ?? FakeData(), extra: extra);

void main() {
  group('#9 playlist cover mosaic', () {
    Override urls(List<String> u) => playlistCoverUrlsProvider.overrideWith((ref, id) async => u);
    const four = ['/tmp/a.png', '/tmp/b.png', '/tmp/c.png', '/tmp/d.png'];
    testWidgets('a picked painted cover:// name wins over 4 song covers', (tester) async {
      await _pump(tester, const PlaylistCover(id: 'p1', size: 100, coverUrl: 'cover://lantern'), extra: [urls(four)]);
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsNothing);
      expect(tester.widget<CoverArt>(find.byType(CoverArt)).gradient, SereneCovers.lantern);
    });

    testWidgets('no cover and 4 song covers draw the mosaic', (tester) async {
      await _pump(tester, const PlaylistCover(id: 'p1', size: 100), extra: [urls(four)]);
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsOneWidget);
    });



    testWidgets('4 links make a 2x2 mosaic', (tester) async {
      await _pump(tester, const PlaylistCover(id: 'p1', size: 100), extra: [urls(four)]);
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(4));
    });

    testWidgets('fewer than 4 use the first one alone', (tester) async {
      await _pump(tester, const PlaylistCover(id: 'p1', size: 100), extra: [urls(four.take(2).toList())]);
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsNothing);
      expect(find.byType(CoverArt), findsOneWidget);
      expect(tester.widget<CoverArt>(find.byType(CoverArt)).image, isNotNull);
    });

    testWidgets('none keeps the stand-in gradient', (tester) async {
      await _pump(tester, const PlaylistCover(id: 'p1', size: 100), extra: [urls(const [])]);
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsNothing);
      expect(tester.widget<CoverArt>(find.byType(CoverArt)).image, isNull);
    });

    testWidgets('a custom cover wins over the mosaic', (tester) async {
      await _pump(tester, const PlaylistCover(id: 'p1', size: 100, coverUrl: '/tmp/own.png'), extra: [urls(four)]);
      expect(find.byKey(const ValueKey('playlist-mosaic')), findsNothing);
      expect(tester.widget<CoverArt>(find.byType(CoverArt)).image, isNotNull);
    });
  });

  group('#6 origin line', () {
    test('relative time', () {
      final now = DateTime(2026, 12, 8, 12);
      int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
      expect(relativeTime(now, ago(const Duration(seconds: 20))), 'just now');
      expect(relativeTime(now, ago(const Duration(minutes: 5))), '5 minutes ago');
      expect(relativeTime(now, ago(const Duration(hours: 1))), '1 hour ago');
      expect(relativeTime(now, ago(const Duration(days: 1))), 'yesterday');
      expect(relativeTime(now, ago(const Duration(days: 3))), '3 days ago');
      expect(relativeTime(now, ago(const Duration(days: 21))), '3 weeks ago');
      expect(relativeTime(now, ago(const Duration(days: 90))), '3 months ago');
    });

    test('source names', () {
      expect(sourceName('https://open.spotify.com/playlist/x', 'sp'), 'Spotify');
      expect(sourceName('https://youtu.be/x', 'yt'), 'YouTube');
      expect(sourceName('https://example.org/x', 'bandcamp'), 'Bandcamp');
    });

    testWidgets('shows From <source> · updated <time> for an imported playlist', (tester) async {
      final now = DateTime(2026, 12, 8, 12);
      final ms = now.subtract(const Duration(days: 3)).millisecondsSinceEpoch;
      await _pump(
        tester,
        PlaylistOriginLine(playlistId: 'p1', clock: () => now),
        extra: [
          playlistOriginProvider.overrideWith(
            (ref, id) async => PlaylistOrigin(pluginId: 'sp', url: 'https://open.spotify.com/playlist/x', lastUpdatedMs: ms),
          ),
        ],
      );
      expect(find.text('From Spotify · updated 3 days ago'), findsOneWidget);
    });

    testWidgets('shows nothing for a playlist you made', (tester) async {
      await _pump(tester, const PlaylistOriginLine(playlistId: 'p1'), extra: [playlistOriginProvider.overrideWith((ref, id) async => null)]);
      expect(find.byKey(const ValueKey('origin-line')), findsNothing);
    });
  });

  group('#7 duplicates when adding to a playlist', () {
    final night = fakePlaylist('p1', 'Night drive');
    List<String>? result;
    var asked = false;

    Future<void> run(WidgetTester tester, List<String> ids, List<String> already) async {
      result = null;
      asked = false;
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.7;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [songsAlreadyInPlaylistProvider.overrideWithValue((pid, ids) async => [for (final i in ids) if (already.contains(i)) i])],
          child: MaterialApp(
            theme: sereneTheme(),
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) => TextButton(
                  onPressed: () async {
                    result = await resolveAddToPlaylist(context, ref, night, ids);
                    asked = true;
                  },
                  child: const Text('go'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('go'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('nothing in common: no question', (tester) async {
      await run(tester, ['a', 'b'], const []);
      expect(asked, isTrue);
      expect(result, ['a', 'b']);
    });

    testWidgets('one song already there: Add anyway adds it', (tester) async {
      await run(tester, ['a'], ['a']);
      expect(find.text('Already in Night drive'), findsOneWidget);
      expect(find.text('Add it anyway?'), findsOneWidget);
      await tester.tap(find.text('Add anyway'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(result, ['a']);
    });

    testWidgets("one song already there: Don't add cancels", (tester) async {
      await run(tester, ['a'], ['a']);
      await tester.tap(find.text("Don't add"));
      await tester.pump(const Duration(milliseconds: 400));
      expect(asked, isTrue);
      expect(result, isNull);
    });

    testWidgets('several, some there: Add new ones only', (tester) async {
      await run(tester, ['a', 'b', 'c'], ['b']);
      expect(find.text('1 of these are already in Night drive'), findsOneWidget);
      await tester.tap(find.text('Add new ones only'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(result, ['a', 'c']);
    });

    testWidgets('several, some there: Add all', (tester) async {
      await run(tester, ['a', 'b', 'c'], ['b']);
      await tester.tap(find.text('Add all'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(result, ['a', 'b', 'c']);
    });

    testWidgets('all there: one OK and nothing is added', (tester) async {
      await run(tester, ['a', 'b'], ['a', 'b']);
      expect(find.text('Both of these are already there.'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(asked, isTrue);
      expect(result, isNull);
    });
  });

  testWidgets('#7 the Add to playlist list marks playlists that hold the song', (tester) async {
    final data = _Data(lists: [fakePlaylist('p1', 'Night drive'), fakePlaylist('p2', 'Work')]);
    await pumpBrowse(
      tester,
      Consumer(builder: (context, ref, _) => TextButton(onPressed: () => showAddToPlaylist(context, ref, ['t1']), child: const Text('open'))),
      data: data,
      extra: [
        playlistsContainingProvider.overrideWithValue((id) async => ['p1']),
        songsAlreadyInPlaylistProvider.overrideWithValue((pid, ids) async => pid == 'p1' ? ids : const []),
        playlistCoverUrlsProvider.overrideWith((ref, id) async => const <String>[]),
      ],
    );
    await tester.tap(find.text('open'));
    await settle(tester);
    expect(find.text('3 songs · Already added'), findsOneWidget);
    expect(find.text('3 songs'), findsOneWidget); // Work, not marked
    // Choosing the marked one asks first; "Don't add" adds nothing.
    await tester.tap(find.text('Night drive'));
    await settle(tester);
    expect(find.text('Already in Night drive'), findsOneWidget);
    await tester.tap(find.text("Don't add"));
    await settle(tester);
    expect(data.added, isEmpty);
  });
}
