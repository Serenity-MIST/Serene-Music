// A sync makes every page read its data again. On a slow phone that takes a while, and the
// rows already there must stay until the new ones are ready.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/library_changes_provider.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/home_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';
import 'package:serene_music/ui/mobile/you/hidden_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/you_backend.dart';

import '../you/fakes.dart' show FakeBackend, testStateOverrides;
import 'fakes.dart';

/// Answers at first; once [stuck], no read ever comes back.
class _Slow extends FakeData {
  _Slow({super.tracks, super.lists, super.mixes, super.library});
  bool stuck = false;
  int waiting = 0;
  Future<T> _or<T>(Future<T> Function() read) {
    if (!stuck) return read();
    waiting++;
    return Completer<T>().future;
  }

  @override
  Future<List<Track>> likedTracks() => _or(super.likedTracks);
  @override
  Future<List<Playlist>> playlists() => _or(super.playlists);
  @override
  Future<List<RecentItem>> recentlyPlayed(int limit) => _or(() => super.recentlyPlayed(limit));
  @override
  Future<List<Mix>> homeMixes() => _or(super.homeMixes);
  @override
  Future<LibraryView> libraryView(LibrarySort s, LibraryFilter f) => _or(() => super.libraryView(s, f));
  @override
  Future<Playlist?> playlist(String id) => _or(() => super.playlist(id));
  @override
  Future<List<Track>> playlistTracks(String id) => _or(() => super.playlistTracks(id));
  @override
  Future<AlbumPage?> albumPage(String id) => _or(() => super.albumPage(id));
  @override
  Future<ArtistPage?> artistPage(String id) => _or(() => super.artistPage(id));
}

class _SlowYou extends FakeBackend {
  bool stuck = false;
  int waiting = 0;
  @override
  Future<List<HiddenItem>> hiddenItems() {
    if (!stuck) return super.hiddenItems();
    waiting++;
    return Completer<List<HiddenItem>>().future;
  }
}

LibraryChange _synced(int n) =>
    LibraryChange(kind: LibraryChangeKind.synced, tables: const ['playlists'], seq: BigInt.from(n));

void main() {
  final songs = [for (var i = 0; i < 12; i++) track('t$i', 'Song number $i')];
  _Slow data() => _Slow(
    tracks: songs,
    lists: [fakePlaylist('p1', 'Low tide mornings')],
    mixes: [mix('m1', 'Daily Mix 1', MixKind.daily)],
    library: LibraryView(
      pinned: const [],
      items: [LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Low tide mornings'))],
    ),
  );

  final pages = <String, (Widget, String)>{
    'Liked songs': (const LikedSongsPage(), 'Song number 1'),
    'playlist': (const PlaylistPageView('p1'), 'Song number 1'),
    'album': (const AlbumPageView('al1'), 'Song number 1'),
    'artist': (const ArtistPageView('ar1'), 'Song number 1'),
    'Library': (const LibraryPage(), 'Low tide mornings'),
    'Home': (const HomePage(), 'Daily Mix 1'),
  };

  for (final MapEntry(key: name, value: (page, text)) in pages.entries) {
    testWidgets('$name keeps what it shows while a sync makes it read again', (tester) async {
      final changes = StreamController<LibraryChange>.broadcast();
      addTearDown(changes.close);
      final d = data();
      await pumpBrowse(tester, page, data: d, extra: [libraryChangesProvider.overrideWith((ref) => changes.stream)]);
      await settle(tester);
      expect(find.text(text), findsWidgets);
      d.stuck = true;
      for (var i = 0; i < 2; i++) {
        changes.add(_synced(i));
        for (var f = 0; f < 15; f++) {
          await tester.pump(const Duration(milliseconds: 100));
          expect(find.text(text), findsWidgets);
          expect(find.byType(LoadingSkeleton), findsNothing);
        }
      }
      expect(d.waiting, greaterThan(0)); // it did read again
    });
  }

  testWidgets('settings pages keep their rows too', (tester) async {
    StaggerIn.enabled = false;
    addTearDown(() => StaggerIn.enabled = true);
    final changes = StreamController<LibraryChange>.broadcast();
    addTearDown(changes.close);
    final you = _SlowYou();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        youBackendProvider.overrideWithValue(you),
        ...testStateOverrides,
        libraryChangesProvider.overrideWith((ref) => changes.stream),
      ],
      child: MaterialApp(theme: sereneTheme(), home: const Scaffold(body: HiddenPage())),
    ));
    await settle(tester);
    expect(find.textContaining('Songs ·'), findsOneWidget);
    you.stuck = true;
    changes.add(_synced(1));
    for (var f = 0; f < 5; f++) {
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.textContaining('Songs ·'), findsOneWidget);
    }
    expect(you.waiting, 1);
  });
}
