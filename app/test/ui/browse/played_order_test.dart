import 'dart:async';

import 'package:flutter/widgets.dart' show Size, ValueKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart' show PlayerSnapshot;
import 'package:serene_music/core/state/private_session_provider.dart';
import 'package:serene_music/ui/mobile/browse/played_order.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

import '../desktop/pc_shell_test.dart' show pumpShell;
import 'fakes.dart';

class _Private extends PrivateSessionNotifier {
  _Private(this.on);
  final bool on;
  @override
  Future<bool> build() async => on;
}

PlayerSnapshot _from(String id, {bool playing = true, ContextType type = ContextType.playlist}) => PlayerSnapshot(
  playing: playing,
  queue: QueueState(items: const [], index: 0, shuffle: false, repeat: RepeatMode.off, positionMs: 0, updatedAt: 0, context: PlayContext(contextType: type, contextId: id)),
);

LibraryEntry _entry(Playlist p) => LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: p);

void main() {
  test('what is started goes above what was played before it', () {
    const o = PlayedOrder({'c': 50}, {'a': 40, 'b': 30, 'c': 10});
    expect(o.sort(['a', 'b', 'c', 'd'], (s) => s), ['c', 'a', 'b', 'd']);
  });

  test('what another device played later stays above', () {
    const o = PlayedOrder({'c': 50}, {'a': 60, 'b': 30, 'c': 10});
    expect(o.sort(['a', 'b', 'c'], (s) => s), ['a', 'c', 'b']);
  });

  test('the last one started is first', () {
    const o = PlayedOrder({'b': 50, 'c': 60}, {});
    expect(o.sort(['a', 'b', 'c'], (s) => s), ['c', 'b', 'a']);
  });

  test('a list that was already saved as played keeps its place', () {
    const o = PlayedOrder({'b': 50}, {'a': 70, 'b': 55});
    expect(o.sort(['a', 'b'], (s) => s), ['a', 'b']);
  });

  Future<Map<String, int>> after(List<PlayerSnapshot> snaps, {bool private = false}) async {
    final player = StreamController<PlayerSnapshot>();
    final c = ProviderContainer(overrides: [
      playerSnapshotProvider.overrideWith((ref) => player.stream),
      privateSessionProvider.overrideWith(() => _Private(private)),
    ]);
    addTearDown(c.dispose);
    addTearDown(player.close);
    await c.read(privateSessionProvider.future);
    c.listen(startedHereProvider, (_, _) {});
    for (final s in snaps) {
      player.add(s);
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return c.read(startedHereProvider);
  }

  test('a queue brought back paused does not count until it plays', () async {
    expect(await after([_from('p1', playing: false)]), isEmpty);
    expect((await after([_from('p1', playing: false), _from('p1')])).keys, ['p1']);
  });

  test('a mix or a private session moves nothing', () async {
    expect(await after([_from('m1', type: ContextType.mix)]), isEmpty);
    expect(await after([_from('p1')], private: true), isEmpty);
  });

  test('a folder is as recent as the list in it', () async {
    final inside = Playlist(id: 'p1', name: 'In', trackCount: 1, totalDurationMs: 1, createdAt: 0, updatedAt: 0, folderId: 'f1');
    final c = ProviderContainer(overrides: [
      browseDataProvider.overrideWithValue(FakeData(lists: [inside], recent: const [RecentItem(contextType: ContextType.playlist, contextId: 'p1', title: 'In', lastPlayedAt: 9)])),
      playerSnapshotProvider.overrideWith((ref) => const Stream.empty()),
      ...pumpBrowseOverrides(),
    ]);
    addTearDown(c.dispose);
    await c.read(playlistsProvider.future);
    await c.read(lastPlayedProvider.future);
    expect(c.read(playedOrderProvider).played, {'p1': 9, 'f1': 9});
  });

  testWidgets('the PC sidebar moves the playlist you start to the top', (t) async {
    desktopOverride = true;
    addTearDown(() => desktopOverride = null);
    final a = fakePlaylist('p1', 'Early train'), b = fakePlaylist('p2', 'Phonk'), c = fakePlaylist('p3', 'Weird');
    final player = StreamController<PlayerSnapshot>.broadcast();
    addTearDown(player.close);
    // Kept as a, b, c; last played c, a, b.
    await pumpShell(
      t,
      size: const Size(1280, 800),
      data: FakeData(lists: [a, b, c], library: LibraryView(pinned: const [], items: [_entry(c), _entry(a), _entry(b)])),
      snapshots: player.stream,
    );
    List<String> order() {
      final at = {for (final id in ['p1', 'p2', 'p3']) id: t.getTopLeft(find.byKey(ValueKey('side-$id'))).dy};
      return at.keys.toList()..sort((x, y) => at[x]!.compareTo(at[y]!));
    }

    expect(order(), ['p3', 'p1', 'p2']);
    player.add(_from('p2'));
    await settle(t);
    expect(order(), ['p2', 'p3', 'p1']);
  });
}
