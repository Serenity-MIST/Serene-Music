// Buttons and filters that did nothing: radio, recent songs, the "kept" switch,
// Library filters, albums offline, share and the search page's back button.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/home_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library/library_item.dart';
import 'package:serene_music/ui/mobile/browse/pages/library/library_parts.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';

import 'fakes.dart';

final _songs = [track('t1', 'First Light'), track('t2', 'Low Tide')];

void main() {
  testWidgets('album: radio plays, and Share is in the menu', (t) async {
    final data = FakeData(tracks: _songs);
    await pumpBrowse(t, const AlbumPageView('al1'), data: data);
    await t.tap(find.byKey(const Key('albumRadio')));
    await t.pump();
    expect(data.calls, contains('radio:album:al1'));
    await t.tap(find.bySemanticsLabel('More'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Share'), findsOneWidget);
  });

  testWidgets('album: a fully saved one has nothing left to download', (t) async {
    final data = FakeData(tracks: _songs, downloaded: {'t1', 't2'});
    await pumpBrowse(t, const AlbumPageView('al1'), data: data);
    await t.tap(find.byKey(const Key('albumDownload')), warnIfMissed: false);
    await t.pump();
    expect(data.calls.where((c) => c.startsWith('dlAlbum')), isEmpty);
  });

  testWidgets('artist: radio plays', (t) async {
    final data = FakeData(tracks: _songs);
    await pumpBrowse(t, const ArtistPageView('ar1'), data: data);
    await t.tap(find.text('Radio'));
    await t.pump();
    expect(data.calls, contains('radio:artist:ar1'));
  });

  testWidgets('a kept playlist: the switch asks, then removes the downloads', (t) async {
    final data = FakeData(tracks: _songs, downloaded: {'t1', 't2'});
    await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
    await t.tap(find.byType(SereneSwitch));
    await t.pump(const Duration(milliseconds: 600));
    expect(data.calls.where((c) => c.startsWith('removeDownloads')), isEmpty);
    await t.tap(find.text('Remove'));
    await t.pump(const Duration(milliseconds: 600));
    expect(data.calls, contains('removeDownloads:t1,t2'));
    await t.pump(const Duration(seconds: 5));
  });

  testWidgets('Jump back in: a song played from Search plays again', (t) async {
    final data = FakeData(
      recent: const [RecentItem(contextType: ContextType.search, contextId: 't1', title: 'First Light', lastPlayedAt: 0)],
      lists: [fakePlaylist('p1', 'Night drive')],
      tracks: _songs,
    );
    await pumpBrowse(t, const HomePage(), data: data);
    await t.tap(find.text('First Light').first);
    await t.pump();
    expect(data.calls, contains('recent:t1'));
  });

  testWidgets('Search opened from another page can go back', (t) async {
    await pumpBrowse(
      t,
      Builder(
        builder: (c) => TextButton(
          onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const SearchPage())),
          child: const Text('open'),
        ),
      ),
      data: FakeData(),
    );
    await t.tap(find.text('open'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    await t.tap(find.bySemanticsLabel('Back'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('Folders are not offered the Liked filter', (t) async {
    await pumpBrowse(
      t,
      Builder(
        builder: (c) => TextButton(onPressed: () => showQuickFilterDialog(c, null, folders: true), child: const Text('open')),
      ),
      data: FakeData(),
    );
    await t.tap(find.text('open'));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Downloaded'), findsOneWidget);
    expect(find.text('Liked'), findsNothing);
  });

  test('offline, an album with a song on the phone still opens', () {
    final e = LibraryEntry(kind: LibraryEntryKind.album, count: 1, album: album('al1', 'Low Tide'));
    expect(LibraryItem(e, offline: true, ready: const {}).unavailable, isTrue);
    expect(LibraryItem(e, offline: true, ready: const {}, onPhone: const {'al1'}).unavailable, isFalse);
  });
}
