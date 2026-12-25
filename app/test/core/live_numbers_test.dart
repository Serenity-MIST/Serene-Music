import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/downloads_changed.dart';
import 'package:serene_music/core/state/library_changes_provider.dart';

DownloadEvent _event(DownloadEventKind kind) => DownloadEvent(kind: kind, trackId: 't1');

void main() {
  test('several changes at once all count', () async {
    final changes = StreamController<LibraryChange>();
    addTearDown(changes.close);
    final c = ProviderContainer(overrides: [libraryChangesProvider.overrideWith((ref) => changes.stream)]);
    addTearDown(c.dispose);
    c.listen(libraryChangedProvider, (_, _) {});
    c.listen(likesChangedProvider, (_, _) {});
    var seq = 0;
    for (final k in [LibraryChangeKind.likes, LibraryChangeKind.library_, LibraryChangeKind.synced, LibraryChangeKind.plays]) {
      changes.add(LibraryChange(kind: k, tables: const [], seq: BigInt.from(++seq)));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(c.read(likesChangedProvider), 1);
    expect(c.read(playsChangedProvider), 1);
    expect(c.read(syncedChangedProvider), 1);
    expect(c.read(libraryChangedProvider), 2);
  });

  testWidgets('counts keep moving while songs keep finishing', (t) async {
    final events = StreamController<DownloadEvent>.broadcast();
    addTearDown(events.close);
    var lists = 0, storage = 0;
    final list = FutureProvider<int>((ref) => followDownloads(ref, () async => ++lists));
    final bytes = FutureProvider<int>((ref) => followDownloads(ref, () async => ++storage, bytes: true));
    final c = ProviderContainer(overrides: [downloadEventsProvider.overrideWithValue(() => events.stream)]);
    c.listen(list, (_, _) {});
    c.listen(bytes, (_, _) {});
    await t.pump();
    for (var i = 0; i < 20; i++) {
      events.add(_event(DownloadEventKind.done));
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(lists, inInclusiveRange(4, 6));
    await t.pump(const Duration(seconds: 3));
    final (l, s) = (lists, storage);
    events.add(_event(DownloadEventKind.progress));
    await t.pump(const Duration(seconds: 3));
    expect(lists, l, reason: 'a song coming in is no new song');
    expect(storage, s + 1);
    c.dispose();
  });

  testWidgets('a slow read is let finish', (t) async {
    final events = StreamController<DownloadEvent>.broadcast();
    addTearDown(events.close);
    var started = 0, finished = 0;
    final slow = FutureProvider<int>((ref) => followDownloads(ref, () async {
          started++;
          await Future<void>.delayed(const Duration(seconds: 5));
          return ++finished;
        }));
    final c = ProviderContainer(overrides: [downloadEventsProvider.overrideWithValue(() => events.stream)]);
    c.listen(slow, (_, _) {});
    for (var i = 0; i < 24; i++) {
      events.add(_event(DownloadEventKind.done));
      await t.pump(const Duration(milliseconds: 500));
    }
    expect(started, lessThanOrEqualTo(3));
    expect(finished, 2);
    await t.pump(const Duration(seconds: 20));
    c.dispose();
  });
}
