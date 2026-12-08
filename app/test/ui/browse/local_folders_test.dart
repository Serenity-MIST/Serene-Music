import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/local_folders/local_folders_data.dart';
import 'package:serene_music/ui/mobile/browse/pages/local_folders/local_folders_page.dart';

import 'fakes.dart';

LocalTrack _lt(String id, String title, String folder) =>
    LocalTrack(track: track(id, title, local: true), path: '$folder/$title.mp3', folderPath: folder);

final _all = [
  _lt('r1', 'Rock One', '/m/Rock'),
  _lt('r2', 'Rock Two', '/m/Rock'),
  _lt('j1', 'Jazz One', '/m/Jazz'),
  _lt('s1', 'Single', '/m'),
];

const _tree = [
  LocalFolderNode(path: '/m', name: 'm', trackCount: 4),
  LocalFolderNode(path: '/m/Jazz', name: 'Jazz', trackCount: 1),
  LocalFolderNode(path: '/m/Rock', name: 'Rock', trackCount: 2),
];

List<Override> _fake({List<LocalFolderNode> tree = _tree, bool failTracks = false}) => [
  localFoldersTreeProvider.overrideWith((ref) async => tree),
  localTracksProvider.overrideWith((ref, path) async {
    if (failTracks) throw Exception('boom');
    return [for (final t in _all) if (path == null || t.folderPath == path || t.folderPath.startsWith('$path/')) t];
  }),
];

Future<FakeData> _open(WidgetTester t, {List<Override>? extra, Widget page = const LocalFoldersPage()}) async {
  final data = FakeData();
  await pumpBrowse(t, page, data: data, extra: extra ?? _fake());
  return data;
}

void main() {
  test('the folder maths finds parents, children and the trail', () {
    expect(parentPath('/m/Rock'), '/m');
    expect(parentPath('/m'), isNull);
    expect(parentPath(r'C:\music\Rock'), r'C:\music');
    expect([for (final n in childFolders(_tree, null)) n.path], ['/m']);
    expect([for (final n in childFolders(_tree, '/m')) n.path], ['/m/Jazz', '/m/Rock']);
    expect([for (final n in trailTo(_tree, '/m/Rock')) n.name], ['m', 'Rock']);
  });

  testWidgets('the top shows the scanned folder with its song count', (t) async {
    await _open(t);
    expect(find.text('m'), findsOneWidget);
    expect(find.text('4 songs'), findsWidgets);
    expect(find.text('Rock One'), findsNothing);
  });

  testWidgets('tapping a folder opens it: sub-folders with counts, then its songs', (t) async {
    await _open(t);
    await t.tap(find.text('m'));
    await settle(t);
    expect(find.text('Rock'), findsWidgets);
    expect(find.text('2 songs'), findsOneWidget);
    expect(find.text('1 song'), findsOneWidget);
    expect(find.text('Single'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('folder-/m/Rock')));
    await settle(t);
    expect(find.text('Rock One'), findsOneWidget);
    expect(find.text('Rock Two'), findsOneWidget);
    expect(find.text('Jazz One'), findsNothing);
  });

  testWidgets('a song plays its folder from that song', (t) async {
    final data = await _open(t);
    await t.tap(find.text('m'));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('folder-/m/Rock')));
    await settle(t);
    await t.tap(find.text('Rock Two'));
    await settle(t);
    expect(data.played, ['tracks:[r1, r2]:1:local:false']);
  });

  testWidgets('the breadcrumb goes back up', (t) async {
    await _open(t);
    await t.tap(find.text('m'));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('folder-/m/Rock')));
    await settle(t);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('folders-breadcrumb')), matching: find.text('m')));
    await settle(t);
    expect(find.byKey(const ValueKey('folder-/m/Rock')), findsOneWidget);
    expect(find.text('Rock One'), findsNothing);
    await t.tap(find.descendant(of: find.byKey(const ValueKey('folders-breadcrumb')), matching: find.text('All folders')));
    await settle(t);
    expect(find.byKey(const ValueKey('folder-/m')), findsOneWidget);
  });

  testWidgets('Flat list shows every song below the folder at once', (t) async {
    final data = await _open(t);
    await t.tap(find.text('m'));
    await settle(t);
    await t.tap(find.byKey(const ValueKey('folders-flat-toggle')));
    await settle(t);
    expect(find.byKey(const ValueKey('folder-/m/Rock')), findsNothing);
    for (final s in ['Rock One', 'Rock Two', 'Jazz One', 'Single']) {
      expect(find.text(s), findsOneWidget);
    }
    await t.tap(find.text('Jazz One'));
    await settle(t);
    expect(data.played, ['tracks:[r1, r2, j1, s1]:2:local:false']);
  });

  testWidgets('no local music shows the empty state', (t) async {
    await _open(t, extra: _fake(tree: const []));
    expect(find.textContaining('No music files'), findsOneWidget);
  });

  testWidgets('a failed folder load says so and can retry', (t) async {
    await _open(t, extra: _fake(failTracks: true));
    await t.tap(find.text('m'));
    await settle(t);
    expect(find.textContaining('Try again'), findsOneWidget);
  });

  group('Library entry', () {
    testWidgets('shows a Folders row when local music exists, opening the page', (t) async {
      await _open(t, page: const LibraryPage());
      expect(find.byKey(const ValueKey('library-local-folders')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('library-local-folders')));
      await settle(t);
      expect(find.byType(LocalFoldersPage), findsOneWidget);
    });

    testWidgets('has no row without local music', (t) async {
      await _open(t, page: const LibraryPage(), extra: _fake(tree: const []));
      expect(find.byKey(const ValueKey('library-local-folders')), findsNothing);
    });
  });
}
