import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/home/home_widgets.dart' show greetingFor;
import 'package:serene_music/ui/mobile/browse/pages/library/library_item.dart';
import 'package:serene_music/ui/mobile/browse/pages/library/library_parts.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/browse/widgets.dart';

import 'fakes.dart';

void main() {
  test('greeting by hour', () {
    String g(int h, [int m = 0]) => greetingFor(DateTime(2026, 12, 8, h, m));
    expect(g(0), 'Good night');
    expect(g(0, 30), 'Good night');
    expect(g(4, 59), 'Good night');
    expect(g(5), 'Good morning');
    expect(g(11, 59), 'Good morning');
    expect(g(12), 'Good afternoon');
    expect(g(16, 59), 'Good afternoon');
    expect(g(17), 'Good evening');
    expect(g(23, 59), 'Good evening');
  });

  LibraryItem item(LibraryEntry e) => LibraryItem(e, offline: false, ready: const {});
  final pl = item(LibraryEntry(kind: LibraryEntryKind.playlist, count: 3, playlist: fakePlaylist('p1', 'Night drive')));
  const fromP1 = PlayContext(contextType: ContextType.playlist, contextId: 'p1', title: 'Night drive');

  test('library item knows when it is the source', () {
    expect(pl.isPlayingFrom(fromP1), isTrue);
    expect(pl.isPlayingFrom(const PlayContext(contextType: ContextType.playlist, contextId: 'p2')), isFalse);
    expect(pl.isPlayingFrom(const PlayContext(contextType: ContextType.album, contextId: 'p1')), isFalse);
    expect(pl.isPlayingFrom(null), isFalse);
    expect(item(const LibraryEntry(kind: LibraryEntryKind.liked, count: 2)).isPlayingFrom(const PlayContext(contextType: ContextType.liked)), isTrue);
  });

  Future<void> pump(WidgetTester tester, Widget w, {PlayContext? ctx, bool playing = true, String? trackId}) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        playingContextProvider.overrideWithValue(ctx),
        isPlayingProvider.overrideWithValue(playing),
        nowPlayingIdProvider.overrideWithValue(trackId),
      ],
      child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: Center(child: w))),
    ));
    await tester.pump();
  }

  Color? titleColor(WidgetTester tester, String t) => tester.widget<Text>(find.text(t)).style?.color;

  testWidgets('library tile shows the mark and amber title only when playing from it', (tester) async {
    await pump(tester, LibraryGridTile(item: pl, onTap: () {}, onLongPress: () {}), ctx: fromP1);
    expect(find.byType(NowPlayingBars), findsOneWidget);
    expect(titleColor(tester, 'Night drive'), SereneColors.amber);

    await pump(tester, LibraryGridTile(item: pl, onTap: () {}, onLongPress: () {}), ctx: null);
    expect(find.byType(NowPlayingBars), findsNothing);
    expect(titleColor(tester, 'Night drive'), SereneColors.ink);
  });

  testWidgets('the mark keeps still when paused', (tester) async {
    await pump(tester, const PlayingMark(), playing: true);
    expect(tester.widget<NowPlayingBars>(find.byType(NowPlayingBars)).animate, isTrue);
    await pump(tester, const PlayingMark(), playing: false);
    expect(tester.widget<NowPlayingBars>(find.byType(NowPlayingBars)).animate, isFalse);
  });

  testWidgets('track row shows the bars only for the playing song, still when paused', (tester) async {
    final t = track('t2', 'Drift Line');
    await pump(tester, BrowseTrackRow(track: t, onPlay: () {}), trackId: 't2', playing: false);
    expect(find.byType(NowPlayingBars), findsOneWidget);
    expect(tester.widget<NowPlayingBars>(find.byType(NowPlayingBars)).animate, isFalse);
    await pump(tester, BrowseTrackRow(track: t, onPlay: () {}), trackId: 't1');
    expect(find.byType(NowPlayingBars), findsNothing);
  });
}
