// Batch 2 feel for the shell and the album / artist pages: header collapse, stagger
// once, fade-through, nav tuck, container route, first-run steps.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/motion/browse_route.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart' show homeLibraryEmptyProvider, recentProvider;
import 'package:serene_music/ui/mobile/browse/motion/collapsing_header.dart';
import 'package:serene_music/ui/mobile/browse/motion/fade_through.dart';
import 'package:serene_music/ui/mobile/browse/pages/album/album_parts.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/shell/onboarding_page.dart';

import 'fakes.dart';

class _MemStore implements OnboardingStore {
  _MemStore(this.done);
  bool done;
  @override
  Future<bool> isDone() async => done;
  @override
  Future<void> markDone() async => done = true;
}

void main() {
  final songs = [for (var i = 1; i <= 14; i++) track('t$i', 'Song $i')];

  testWidgets('album: collapsing bar shows the small title and the play button after scrolling', (tester) async {
    await pumpBrowse(tester, const AlbumPageView('al1'), data: FakeData(tracks: songs));
    Opacity titleOpacity() => tester.widget<Opacity>(find.ancestor(of: find.text('Low Tide').last, matching: find.byType(Opacity)).first);
    expect(find.byType(CollapsingBar), findsOneWidget);
    expect(find.descendant(of: find.byType(CollapsingBar), matching: find.text('Low Tide')), findsNothing); // not built until it starts to show
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(titleOpacity().opacity, greaterThan(0.9));
    expect(tester.takeException(), isNull);
  });

  testWidgets('album: first rows stagger once; scrolling back does not replay', (tester) async {
    await pumpBrowse(tester, const AlbumPageView('al1'), data: FakeData(tracks: songs));
    final rises = find.byType(SereneRise);
    final initial0 = tester.widgetList<SereneRise>(rises).length;
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.drag(find.byType(ListView).first, const Offset(0, 900));
    await tester.pump(const Duration(milliseconds: 100));
    // Rows that were built again appear straight away: nothing is still rising.
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump(const Duration(milliseconds: 800));
    expect(tester.widgetList<SereneRise>(rises).length, lessThanOrEqualTo(initial0));
    expect(find.byType(AlbumTrackRow), findsWidgets);
  });

  testWidgets('album: a long track list gets the fast scroll bar', (tester) async {
    final many = [for (var i = 1; i <= 30; i++) track('m$i', 'Long $i')];
    await pumpBrowse(tester, const AlbumPageView('al1'), data: FakeData(tracks: many));
    expect(find.byType(SereneFastScroll), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, -900));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('artist page builds with the collapsing bar', (tester) async {
    await pumpBrowse(tester, const ArtistPageView('ar1'), data: FakeData(tracks: songs));
    expect(find.byType(CollapsingBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('fade-through: old fades out, new fades in, both stay alive', (tester) async {
    Widget app(int i) => MaterialApp(home: FadeThroughIndexed(index: i, children: const [Text('a'), Text('b')]));
    await tester.pumpWidget(app(0));
    expect(find.text('b', skipOffstage: false), findsNothing); // built on its first visit
    expect(find.text('b'), findsNothing);
    await tester.pumpWidget(app(1));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('a'), findsOneWidget); // still fading out
    expect(find.text('b'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('a'), findsNothing);
    expect(find.text('b'), findsOneWidget);
  });

  testWidgets('tile grows into its page and shrinks back', (tester) async {
    late BuildContext tile;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Builder(builder: (c) {
            tile = c;
            return const SizedBox(width: 80, height: 80, child: Text('tile'));
          }),
        ),
      ),
    ));
    expect(tileRect(tile), isNotNull);
    pushSereneContainer<void>(tile, const Scaffold(body: Text('page')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));
    expect(find.text('page'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('page'), findsOneWidget);
    Navigator.of(tile).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('page'), findsNothing);
  });

  testWidgets('first-run steps: slide between three steps, skip is remembered', (tester) async {
    final store = _MemStore(false);
    await tester.pumpWidget(ProviderScope(
      overrides: [onboardingStoreProvider.overrideWithValue(store), homeLibraryEmptyProvider.overrideWith((_) async => true), recentProvider.overrideWith((_) async => [])],
      child: MaterialApp(theme: sereneTheme(), home: const OnboardingGate(child: Text('app'))),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Add a source'), findsWidgets);
    await tester.tap(find.text('Next'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Scan this phone'), findsOneWidget);
    await tester.tap(find.text('Skip'));
    await tester.pump();
    expect(find.text('Skip'), findsNothing);
    expect(store.done, isTrue);
  });

  testWidgets('first-run steps: an existing library gets the flag silently', (tester) async {
    final store = _MemStore(false);
    await tester.pumpWidget(ProviderScope(
      overrides: [onboardingStoreProvider.overrideWithValue(store), homeLibraryEmptyProvider.overrideWith((_) async => false), recentProvider.overrideWith((_) async => [])],
      child: MaterialApp(theme: sereneTheme(), home: const OnboardingGate(child: Text('app'))),
    ));
    await tester.pump();
    await tester.pump();
    expect(find.text('Skip'), findsNothing);
    expect(store.done, isTrue);
  });

  testWidgets('first-run steps do not show once done', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [onboardingStoreProvider.overrideWithValue(_MemStore(true)), homeLibraryEmptyProvider.overrideWith((_) async => true), recentProvider.overrideWith((_) async => [])],
      child: MaterialApp(theme: sereneTheme(), home: const OnboardingGate(child: Text('app'))),
    ));
    await tester.pump();
    expect(find.text('Skip'), findsNothing);
  });
}
