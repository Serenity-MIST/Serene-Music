import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';

import 'fakes.dart';

/// A playlist that really changes.
class _Lists extends FakeData {
  _Lists(List<Track> songs) : super(lists: [fakePlaylist('p1', 'Night drive')]) {
    for (final s in songs) {
      _add(s);
    }
  }
  final items = <PlaylistItem>[];
  final _all = <String, Track>{};
  int _n = 0;
  bool broken = false;

  void _add(Track t) {
    _all[t.id] = t;
    items.add(PlaylistItem(id: 'i${_n++}', playlistId: 'p1', track: t, addedAt: 0));
  }

  List<String> get order => [for (final i in items) i.track.id];

  @override
  Future<List<PlaylistItem>> playlistItems(String id) async => [...items];
  @override
  Future<List<Track>> playlistTracks(String id) async => [for (final i in items) i.track];
  @override
  Future<void> removePlaylistItems(List<String> itemIds) async {
    if (broken) throw StateError('no');
    items.removeWhere((i) => itemIds.contains(i.id));
  }

  @override
  Future<void> addToPlaylist(String playlistId, List<String> ids) async => ids.map((i) => _all[i]!).forEach(_add);
  @override
  Future<void> movePlaylistItem(String itemId, InsertAt at) async {
    final item = items.firstWhere((i) => i.id == itemId);
    items.remove(item);
    final to = items.indexWhere((i) => i.id == at.id);
    items.insert(at.kind == InsertAtKind.after ? to + 1 : to, item);
  }
}

final _songs = [track('t1', 'First Light'), track('t2', 'Drift Line'), track('t3', 'Green Hour')];

Future<void> _remove(WidgetTester t, String title) async {
  await t.longPress(find.text(title).last);
  await settle(t);
  final row = find.text('Remove from this playlist');
  await t.ensureVisible(row);
  await settle(t);
  await t.tap(row);
  await settle(t);
}

void main() {
  Future<_Lists> open(WidgetTester t, List<Track> songs) async {
    final data = _Lists(songs);
    await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
    t.view.physicalSize = const Size(1080, 3600);
    await settle(t);
    return data;
  }

  for (final (title, id) in [('First Light', 't1'), ('Drift Line', 't2'), ('Green Hour', 't3')]) {
    testWidgets('hold $title: it goes at once, and Undo puts it back in its place', (t) async {
      final data = await open(t, _songs);
      await _remove(t, title);
      expect(data.order, [for (final s in _songs) if (s.id != id) s.id]);
      expect(find.text(title), findsNothing);
      expect(find.text('Removed $title'), findsOneWidget);
      await t.tap(find.text('Undo'));
      await settle(t);
      expect(data.order, ['t1', 't2', 't3']);
      expect(find.text(title), findsOneWidget);
    });
  }

  testWidgets('the only song can go and come back too', (t) async {
    final data = await open(t, [_songs.first]);
    await _remove(t, 'First Light');
    expect(data.order, isEmpty);
    await t.tap(find.text('Undo'));
    await settle(t);
    expect(data.order, ['t1']);
  });

  testWidgets('when it does not work the song stays and Serene says so', (t) async {
    final data = await open(t, _songs)..broken = true;
    await _remove(t, 'Drift Line');
    expect(data.order, ['t1', 't2', 't3']);
    expect(find.text("Couldn't remove the song."), findsOneWidget);
  });
}
