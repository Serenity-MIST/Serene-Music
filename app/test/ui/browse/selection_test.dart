// Select many songs (plan #22): long-press a row, choose Select, tap to pick, collect across pages,
// then add all to a playlist or the queue from the tray.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/browse/selection/selection.dart';
import 'package:serene_music/ui/mobile/browse/selection/selection_tray.dart';

import 'fakes.dart';

class _Data extends FakeData {
  _Data({super.tracks, super.lists});
  final added = <String>[];
  @override
  Future<void> addToPlaylist(String playlistId, List<String> trackIds) async => added.add('$playlistId:$trackIds');
}

ProviderContainer _container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(Scaffold).first));

void main() {
  final songs = [
    track('t1', 'First Light'),
    track('t2', 'Drift Line'),
    track('t3', 'Green Hour'),
  ];

  Future<_Data> open(WidgetTester tester) async {
    final data = _Data(tracks: songs, lists: [fakePlaylist('p1', 'Low tide mornings')]);
    await pumpBrowse(tester, const LikedSongsPage(), data: data);
    return data;
  }

  /// Long-press opens the song's menu (as on Spotify); "Select" in it starts select mode with the song picked.
  Future<void> startSelecting(WidgetTester tester, {String song = 'First Light'}) async {
    await tester.longPress(find.text(song));
    await settle(tester);
    await tester.tap(find.text('Select'));
    await settle(tester);
  }

  testWidgets('long-press opens the song menu, with Select, and does not start selecting', (tester) async {
    await open(tester);
    await tester.longPress(find.text('First Light'));
    await settle(tester);
    expect(find.text('Select'), findsOneWidget);
    expect(find.text('Play next'), findsOneWidget);
    expect(find.text('Add to playlist'), findsOneWidget);
    expect(find.byKey(const Key('selectionTray')), findsNothing);
    expect(_container(tester).read(selectionProvider), isEmpty);
  });

  testWidgets('Select in the song menu enters select mode with that song picked', (tester) async {
    await open(tester);
    await startSelecting(tester, song: 'Drift Line');
    expect(find.text('1 selected'), findsOneWidget);
    expect(_container(tester).read(selectionProvider), ['t2']);
  });

  testWidgets('taps pick and drop; the tray counts', (tester) async {
    await open(tester);
    expect(find.byKey(const Key('selectionTray')), findsNothing);
    await startSelecting(tester);
    expect(find.text('1 selected'), findsOneWidget);
    expect(find.byType(SelectTick), findsNWidgets(3)); // every row shows a ring or tick
    await tester.tap(find.text('Drift Line'), warnIfMissed: false);
    await settle(tester);
    expect(find.text('2 selected'), findsOneWidget);
    await tester.tap(find.text('Drift Line'), warnIfMissed: false);
    await settle(tester);
    expect(find.text('1 selected'), findsOneWidget);
    expect(_container(tester).read(selectionProvider), ['t1']);
    // A tap does not play while selecting.
    await tester.tap(find.text('Green Hour'), warnIfMissed: false);
    await settle(tester);
    expect(find.text('2 selected'), findsOneWidget);
  });

  testWidgets('dropping the last song leaves select mode', (tester) async {
    await open(tester);
    await startSelecting(tester);
    await tester.tap(find.text('First Light'), warnIfMissed: false);
    await settle(tester);
    expect(find.byKey(const Key('selectionTray')), findsNothing);
    expect(find.byType(SelectTick), findsNothing);
  });

  testWidgets('Clear leaves select mode', (tester) async {
    await open(tester);
    await startSelecting(tester);
    await tester.tap(find.text('Clear'));
    await settle(tester);
    expect(find.byKey(const Key('selectionTray')), findsNothing);
    expect(_container(tester).read(selectionProvider), isEmpty);
  });

  testWidgets('back leaves select mode before leaving the page', (tester) async {
    await open(tester);
    await startSelecting(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.byKey(const Key('selectionTray')), findsNothing);
    expect(find.text('First Light'), findsOneWidget); // still on the page
  });

  testWidgets('the selection survives another page, so songs can be collected from several', (tester) async {
    await open(tester);
    await startSelecting(tester);
    final nav = Navigator.of(tester.element(find.byType(LikedSongsPage)));
    nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: AlbumPageView('al1'))));
    await settle(tester);
    await settle(tester);
    // The tray (Download, Add to playlist, Add to queue) is taller than it was: a tall screen keeps the album's rows clear of it.
    tester.view.physicalSize = const Size(1080, 4200);
    await settle(tester);
    expect(find.text('1 selected'), findsOneWidget);
    await tester.tap(find.text('Drift Line'), warnIfMissed: false);
    await settle(tester);
    expect(find.text('2 selected'), findsOneWidget);
    expect(_container(tester).read(selectionProvider), ['t1', 't2']);
  });

  testWidgets('Add to queue sends every picked song, then leaves select mode', (tester) async {
    final data = await open(tester);
    await startSelecting(tester);
    await tester.tap(find.text('Green Hour'), warnIfMissed: false);
    await settle(tester);
    await tester.tap(find.byKey(const Key('selectionAddTo')));
    await settle(tester);
    await tester.tap(find.text('Add to queue'));
    await settle(tester);
    expect(data.calls, contains('queue:[t1, t3]'));
    expect(find.byKey(const Key('selectionTray')), findsNothing);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Add to playlist opens the picker and adds every picked song', (tester) async {
    final data = await open(tester);
    await startSelecting(tester);
    await tester.tap(find.text('Drift Line'), warnIfMissed: false);
    await settle(tester);
    await tester.tap(find.byKey(const Key('selectionAddTo')));
    await settle(tester);
    expect(find.text('Add to queue'), findsOneWidget); // the choice
    await tester.tap(find.text('Add to playlist'));
    await settle(tester);
    await tester.tap(find.text('Low tide mornings'));
    await settle(tester);
    expect(data.added, ['p1:[t1, t2]']);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('swipe still works when not selecting', (tester) async {
    final data = await open(tester);
    await tester.drag(find.text('Drift Line'), const Offset(600, 0));
    await settle(tester);
    expect(data.calls, contains('queue:[t2]'));
    await tester.pump(const Duration(seconds: 4));
  });
}
