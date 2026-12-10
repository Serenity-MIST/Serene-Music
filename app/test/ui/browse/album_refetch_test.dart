// R3: an open album is fetched once, plus one refresh for a real change; plays, downloads finishing
// and the player never re-read it, and a count that differs from the list (26 vs 8) is not retried.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/library_changes_provider.dart' show libraryChangesProvider;
import 'package:serene_music/ui/mobile/browse/album_totals.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/download_activity.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

import 'fakes.dart';

class _Data extends FakeData {
  _Data() : super(tracks: [for (var i = 0; i < 8; i++) track('t$i', 'Song $i')]);
  int albumReads = 0;
  int countReads = 0;

  @override
  Future<AlbumPage?> albumPage(String id) async {
    albumReads++;
    return AlbumPage(
      album: Album(id: id, title: 'Amukelani', artists: const [], artistDisplay: 'Kelvin Momo', genres: const [], trackCount: 26),
      tracks: tracks,
      saved: false,
    );
  }

  @override
  Future<Map<String, DownloadCount>> downloadCounts() async {
    countReads++;
    return const {};
  }
}

int _seq = 0;
LibraryChange change(LibraryChangeKind k) => LibraryChange(kind: k, tables: const [], seq: BigInt.from(++_seq));

void main() {
  testWidgets('five idle seconds of download, play and library events read the album at most twice', (t) async {
    final data = _Data();
    final downloads = StreamController<DownloadEvent>.broadcast();
    final changes = StreamController<LibraryChange>.broadcast();
    addTearDown(downloads.close);
    addTearDown(changes.close);

    await pumpBrowse(
      t,
      Column(children: [
        const Expanded(child: AlbumPageView('al1')),
        Consumer(builder: (c, ref, _) {
          ref.watch(downloadCountsProvider);
          return const SizedBox.shrink();
        }),
      ]),
      data: data,
      extra: [
        downloadEventsProvider.overrideWithValue(() => downloads.stream),
        libraryChangesProvider.overrideWith((ref) => changes.stream),
      ],
    );
    await t.pump(const Duration(milliseconds: 500));
    expect(data.albumReads, 1);
    expect(find.text('Amukelani'), findsWidgets);
    final countsAtOpen = data.countReads;

    for (var s = 0; s < 5; s++) {
      downloads.add(DownloadEvent(kind: DownloadEventKind.progress, trackId: 't1', bytesDone: s, bytesTotal: 10));
      downloads.add(const DownloadEvent(kind: DownloadEventKind.done, trackId: 't2'));
      changes.add(change(LibraryChangeKind.plays));
      changes.add(change(LibraryChangeKind.likes));
      changes.add(change(LibraryChangeKind.mixes));
      if (s == 1) {
        // Three syncs in a burst: one refresh.
        changes.add(change(LibraryChangeKind.synced));
        changes.add(change(LibraryChangeKind.synced));
        changes.add(change(LibraryChangeKind.synced));
      }
      await t.pump(const Duration(seconds: 1));
    }
    await t.pump(const Duration(seconds: 3));

    expect(data.albumReads, lessThanOrEqualTo(2), reason: 'open + one refresh for the sync burst');
    // Finished downloads recount the lists once per burst, not once per song.
    expect(data.countReads - countsAtOpen, lessThanOrEqualTo(2));
  });

  testWidgets('a header count above the list is shown as it is, with no retry', (t) async {
    final data = _Data();
    await pumpBrowse(t, const AlbumPageView('al1'), data: data);
    await t.pump(const Duration(seconds: 6));
    expect(data.albumReads, 1);
    expect(find.text('Song 0'), findsWidgets);
  });

  test('AlbumTotals asks Core once per album, however often the counts are rebuilt', () async {
    final totals = AlbumTotals();
    final asked = <String>[];
    Future<int?> fetch(String id) async {
      asked.add(id);
      return id == 'gone' ? null : 8;
    }

    final first = await totals.totalsFor(['a', 'b', 'a'], fetch);
    final second = await totals.totalsFor(['a', 'b'], fetch);
    expect(first, {'a': 8, 'b': 8});
    expect(second, {'a': 8, 'b': 8});
    expect(asked, ['a', 'b']);
    // At the same time: still once.
    final both = await Future.wait([totals.totalsFor(['c'], fetch), totals.totalsFor(['c'], fetch)]);
    expect(asked.where((x) => x == 'c').length, 1);
    expect(both.first, {'c': 8});
    // A missing album is left out and tried again next time.
    expect(await totals.totalsFor(['gone'], fetch), isEmpty);
    totals.set('a', 26);
    expect(totals['a'], 26);
  });

  group('download counts use the library song count, never the album page', () {
    setUp(albumTotals.clear);

    test('counts are downloaded-of-total for albums Core knows, and the total is asked once per album', () async {
      final asked = <String>[];
      Future<int?> songCount(String id) async {
        asked.add(id);
        return {'al1': 12, 'al2': 8}[id];
      }

      final first = await albumDownloadCounts({'al1': 3, 'al2': 8}, songCount);
      final second = await albumDownloadCounts({'al1': 4, 'al2': 8}, songCount);
      // The same numbers the album page gave: downloaded of the album's song count.
      expect(first['al1']!.onPhone, 3);
      expect(first['al1']!.total, 12);
      expect(first['al2']!.total, 8);
      expect(second['al1']!.onPhone, 4);
      expect(second['al1']!.total, 12);
      expect(asked, ['al1', 'al2']);
    });

    test('an unknown (null) or failed count shows only what we have', () async {
      final out = await albumDownloadCounts({'x': 2, 'y': 5}, (id) async {
        if (id == 'y') throw StateError('no core');
        return null;
      });
      expect(out['x']!.onPhone, 2);
      expect(out['x']!.total, 2);
      expect(out['y']!.total, 5);
    });

  });
}
