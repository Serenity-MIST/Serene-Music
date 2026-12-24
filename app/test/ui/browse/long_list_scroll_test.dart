// A long list must not stand still while it is scrolled fast (item 33): after a slow
// frame, or a drag of the fast-scroll thumb, only the rows near the screen are built.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/browse/row_list.dart';

import 'fakes.dart';

final _list = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first;

void main() {
  final tracks = [for (var i = 0; i < 3000; i++) track('t$i', 'Song number $i')];
  final library = LibraryView(pinned: const [], items: [
    for (var i = 0; i < 400; i++) LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p$i', 'List $i')),
  ]);

  Future<int> rowsBuilt(WidgetTester t, Duration frame) async {
    var rows = 0;
    debugOnRebuildDirtyWidget = (e, _) {
      if (e.widget is TrackRow || (e.widget is MediaRow && e.findAncestorWidgetOfExactType<TrackRow>() == null)) rows++;
    };
    await t.pump(frame);
    debugOnRebuildDirtyWidget = null;
    return rows;
  }

  for (final (name, page) in <(String, Widget)>[
    ('liked songs', const LikedSongsPage()),
    ('a playlist', const PlaylistPageView('p1', hiddenIds: {}, keptBy: '')),
    ('the library', const LibraryPage()),
  ]) {
    testWidgets('$name: one far jump or slow frame builds only the rows near the screen', (t) async {
      await pumpBrowse(t, page, data: FakeData(tracks: tracks, library: library));
      final pos = t.state<ScrollableState>(_list).position;
      await t.fling(_list, const Offset(0, -600), 9000);
      expect(await rowsBuilt(t, const Duration(milliseconds: 400)), lessThan(70));
      await t.pumpAndSettle();
      pos.jumpTo(pos.maxScrollExtent * 0.8);
      expect(await rowsBuilt(t, const Duration(milliseconds: 16)), lessThan(70));
      // The words are there in that same frame.
      expect(find.textContaining(name == 'the library' ? 'List 3' : 'Song number 2'), findsWidgets);
    });
  }

  testWidgets('every kind of song row is as tall as the list expects', (t) async {
    final three = [track('a', 'Playing now, with a title far too long to fit on one line of any phone'), track('b', 'Hidden'), track('c', 'Downloaded')];
    await pumpBrowse(
      t,
      const PlaylistPageView('p1', hiddenIds: {'b'}, keptBy: ''),
      data: FakeData(tracks: three, downloaded: const {'c'}),
      extra: [nowPlayingIdProvider.overrideWithValue('a'), isPlayingProvider.overrideWithValue(false)],
    );
    // Laid out freely, each row must want no more than the prototype's height.
    final inList = t.getSize(find.byType(MediaRow).first).height;
    for (final row in [
      RowListView.songPrototype(),
      const TrackRow(title: 'Long title that goes on and on and on and on and on', artist: 'X', compact: true, nowPlaying: true, isPlayingAnimation: false),
      const TrackRow(title: 'T', artist: 'X', compact: true, downloaded: true, duration: '3:00'),
      MediaRow(compact: true, title: 'T', subtitle: 'X', cover: CoverArt(size: dp(88)), trailing: const SereneTag('Hidden', icon: SereneIcons.eyeOffAlt, small: true)),
    ]) {
      await t.pumpWidget(MaterialApp(theme: sereneTheme(), home: Material(child: Column(children: [SizedBox(width: 380, child: row)]))));
      await t.pump();
      expect(t.getSize(find.byType(MediaRow)).height, closeTo(inList, 0.01), reason: '$row');
    }
  });
}
