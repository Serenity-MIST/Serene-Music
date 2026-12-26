// Library entry points for the Home extras: New smart playlist, Snoozed songs, Pin to Home.
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart' show albumPlaysProvider;
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart';
import 'package:serene_music/ui/mobile/browse/features/smart_playlist_page.dart';
import 'package:serene_music/ui/mobile/browse/features/snooze.dart';
import 'package:serene_music/ui/mobile/browse/pages/library/library_item.dart';
import 'package:serene_music/ui/mobile/browse/pages/library/library_parts.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';

import 'fakes.dart';
import 'library_chips.dart';

class Fx extends HomeExtrasBackend {
  Fx({this.snoozedList = const []});
  final List<SnoozedTrack> snoozedList;
  final pinList = <HomePin>[];
  final calls = <String>[];

  @override
  Future<List<HomePin>> pins() async => [...pinList];
  @override
  Future<void> pin(PinKind kind, String id) async {
    calls.add('pin:${kind.name}:$id');
    pinList.add(HomePin(kind: kind, id: id, title: id, subtitle: ''));
  }

  @override
  Future<void> unpin(PinKind kind, String id) async {
    calls.add('unpin:${kind.name}:$id');
    pinList.removeWhere((p) => p.kind == kind && p.id == id);
  }

  @override
  Future<List<SnoozedTrack>> snoozed() async => snoozedList;
  @override
  Future<List<SmartRule>?> smartRules(String id) async => null;
}

class _Data extends FakeData {
  _Data({super.library});
  @override
  Future<void> deletePlaylist(String id) async => calls.add('deletePlaylist:$id');
}

FakeData data() => _Data(
      library: LibraryView(
        pinned: const [],
        items: [
          LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Night drive')),
          LibraryEntry(kind: LibraryEntryKind.album, count: 5, album: album('al1', 'Low Tide')),
          const LibraryEntry(kind: LibraryEntryKind.liked, count: 4),
        ],
      ),
    );

Future<void> openLibrary(WidgetTester t, Fx fx, {FakeData? library}) async {
  await pumpBrowse(t, const LibraryPage(), data: library ?? data(), extra: [homeExtrasBackendProvider.overrideWithValue(fx), albumPlaysProvider.overrideWith((ref) async => {})]);
  await t.pump(const Duration(seconds: 1));
}

Future<void> open(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('the + menu has New smart playlist, which opens the smart playlist page', (t) async {
    await openLibrary(t, Fx());
    await t.tap(find.byWidgetPredicate((w) => w is IconCircleButton && w.icon == SereneIcons.plus).first);
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('New playlist'), findsOneWidget);
    await t.ensureVisible(find.text('New smart playlist'));
    await t.tap(find.text('New smart playlist'));
    await open(t);
    expect(find.byType(SmartPlaylistPage), findsOneWidget);
  });

  testWidgets('Snoozed songs shows only when something is snoozed, and opens the list', (t) async {
    final snoozed = [SnoozedTrack(track: track('t1', 'First Light'), untilMs: DateTime(2027, 1, 7).millisecondsSinceEpoch)];
    await openLibrary(t, Fx(snoozedList: snoozed));
    expect(find.text('Snoozed songs'), findsOneWidget);
    expect(find.text('1 song resting for now'), findsOneWidget);
    await t.tap(find.text('Snoozed songs'));
    await open(t);
    expect(find.byType(SnoozedSongsPage), findsOneWidget);
  });

  testWidgets('no Snoozed songs row when nothing is snoozed', (t) async {
    await openLibrary(t, Fx());
    expect(find.text('Snoozed songs'), findsNothing);
  });

  testWidgets('holding a playlist can delete it, after asking', (t) async {
    final lib = data();
    await openLibrary(t, Fx(), library: lib);
    await t.longPress(find.text('Night drive'));
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Delete playlist'));
    await t.pump(const Duration(milliseconds: 500));
    await t.pump(const Duration(milliseconds: 500));
    expect(lib.calls, isEmpty);
    expect(find.text("Delete 'Night drive'?"), findsOneWidget);
    await t.tap(find.text('Delete'));
    await t.pump(const Duration(milliseconds: 500));
    expect(lib.calls, ['deletePlaylist:p1']);
  });

  testWidgets('a downloaded playlist looks like any other in Library, as rows and as a grid', (t) async {
    final data = FakeData(
      library: LibraryView(pinned: const [], items: [LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Night drive'))]),
      lists: [fakePlaylist('p1', 'Night drive')],
      ready: {'p1'},
    );
    await pumpBrowse(t, const LibraryPage(), data: data);
    expect(find.text('Night drive'), findsOneWidget);
    expect(find.byType(SereneDownloadMark), findsNothing);
    final item = LibraryItem(data.library.items.first, offline: false, ready: const {'p1'});
    await pumpBrowse(t, LibraryGridTile(item: item, onTap: () {}, onLongPress: () {}), data: data);
    expect(find.text('Night drive'), findsOneWidget);
    expect(find.byType(SereneDownloadMark), findsNothing);
  });

  testWidgets('a playlist in Library can be pinned to Home, then unpinned', (t) async {
    final fx = Fx();
    await openLibrary(t, fx);
    await t.longPress(find.text('Night drive'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Pin to the top'), findsOneWidget); // the old item is still there
    await t.tap(find.text('Pin to Home'));
    await t.pump(const Duration(milliseconds: 500));
    expect(fx.calls, ['pin:playlist:p1']);
    await t.pump(const Duration(seconds: 1));
    await t.longPress(find.text('Night drive'));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Unpin from Home'), findsOneWidget);
    await t.tap(find.text('Unpin from Home'));
    await t.pump(const Duration(milliseconds: 500));
    expect(fx.calls, ['pin:playlist:p1', 'unpin:playlist:p1']);
  });

  testWidgets('an album can be pinned to Home too', (t) async {
    final fx = Fx();
    await openLibrary(t, fx);
    await tapLibraryChip(t, 'Albums');
    await t.longPress(find.text('Low Tide'));
    await t.pump(const Duration(milliseconds: 500));
    await t.tap(find.text('Pin to Home'));
    await t.pump(const Duration(milliseconds: 500));
    expect(fx.calls, ['pin:album:al1']);
  });
}
