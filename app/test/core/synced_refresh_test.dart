import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/library_changes_provider.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

/// Counts how often the library and playlist lists are read from the core.
class _CountingData implements BrowseData {
  int libraryReads = 0;
  int playlistReads = 0;

  @override
  Future<LibraryView> libraryView(LibrarySort sort, LibraryFilter filter) async {
    libraryReads++;
    return const LibraryView(pinned: [], items: []);
  }

  @override
  Future<List<Playlist>> playlists() async {
    playlistReads++;
    return const <Playlist>[];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('${invocation.memberName}');
}

void main() {
  test('a Synced change re-runs the library and playlist providers', () async {
    final changes = StreamController<LibraryChange>();
    addTearDown(changes.close);
    final data = _CountingData();
    final container = ProviderContainer(
      overrides: [
        browseDataProvider.overrideWithValue(data),
        libraryChangesProvider.overrideWith((ref) => changes.stream),
      ],
    );
    addTearDown(container.dispose);

    const query = LibraryQuery(LibrarySort.recent, LibraryFilter.all);
    // Keep both alive and listening, like a screen would.
    container.listen(libraryProvider(query), (_, _) {});
    container.listen(playlistsProvider, (_, _) {});
    await container.read(libraryProvider(query).future);
    await container.read(playlistsProvider.future);
    expect(data.libraryReads, 1);
    expect(data.playlistReads, 1);

    // A play does not touch synced tables: nothing re-runs.
    changes.add(LibraryChange(kind: LibraryChangeKind.plays, trackId: 't1', tables: [], seq: BigInt.from(1)));
    await Future<void>.delayed(Duration.zero);
    await container.read(playlistsProvider.future);
    expect(data.playlistReads, 1);

    // Synced data from another phone: both re-run by themselves.
    changes.add(LibraryChange(kind: LibraryChangeKind.synced, tables: ['playlists', 'tracks'], seq: BigInt.from(2)));
    await Future<void>.delayed(Duration.zero);
    await container.read(libraryProvider(query).future);
    await container.read(playlistsProvider.future);
    expect(container.read(syncedChangedProvider), 1);
    expect(data.libraryReads, 2);
    expect(data.playlistReads, 2);
  });
}
