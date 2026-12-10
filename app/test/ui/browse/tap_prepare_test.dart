// v0.4.0 P3: a finger going down on a song row asks the preparer to get that song ready,
// before the tap finishes. Rows that cannot play (offline, not on the phone) do not.
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/track_preparer.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';

import 'fakes.dart';

class _Preparer implements TrackPreparer {
  final touched = <String>[];
  @override
  void touch(String trackId) => touched.add(trackId);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final _songs = [track('t1', 'First Light'), track('t2', 'Drift Line'), track('t3', 'Green Hour')];

Future<void> _down(WidgetTester t, String song) async {
  final g = await t.startGesture(t.getCenter(find.text(song).last));
  await t.pump(const Duration(milliseconds: 20));
  await g.up();
  await settle(t);
}

void main() {
  testWidgets('playlist: pressing down on a row touches that song', (t) async {
    final prep = _Preparer();
    await pumpBrowse(t, const PlaylistPageView('p1'), data: FakeData(tracks: _songs), preparer: trackPreparerProvider.overrideWithValue(prep));
    await _down(t, 'Drift Line');
    expect(prep.touched, ['t2']);
  });

  testWidgets('Search: pressing down on a song touches it', (t) async {
    final prep = _Preparer();
    await pumpBrowse(t, const SearchPage(initialQuery: 'light'),
        data: FakeData(searchResult: SearchView(tracks: _songs)), preparer: trackPreparerProvider.overrideWithValue(prep));
    await _down(t, 'Green Hour');
    expect(prep.touched, ['t3']);
  });

  testWidgets('album: pressing down on a row touches that song', (t) async {
    final prep = _Preparer();
    await pumpBrowse(t, const AlbumPageView('al1'), data: FakeData(tracks: _songs), preparer: trackPreparerProvider.overrideWithValue(prep));
    await _down(t, 'Drift Line');
    expect(prep.touched, ['t2']);
  });

  testWidgets('Liked songs: pressing down on a row touches that song', (t) async {
    final prep = _Preparer();
    await pumpBrowse(t, const LikedSongsPage(), data: FakeData(tracks: _songs), preparer: trackPreparerProvider.overrideWithValue(prep));
    await _down(t, 'First Light');
    expect(prep.touched, ['t1']);
  });

  testWidgets('offline, a song that is not on the phone is not prepared', (t) async {
    final prep = _Preparer();
    await pumpBrowse(t, const PlaylistPageView('p1'),
        data: FakeData(tracks: _songs), offline: true, preparer: trackPreparerProvider.overrideWithValue(prep));
    await _down(t, 'Drift Line');
    expect(prep.touched, isEmpty);
  });
}
