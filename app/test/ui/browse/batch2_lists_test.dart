import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/async_view.dart';
import 'package:serene_music/ui/mobile/browse/fold_away.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';
import 'package:serene_music/ui/mobile/browse/rise_once.dart';
import 'package:serene_music/ui/mobile/browse/shelf.dart';
import 'package:serene_music/ui/mobile/browse/swipe_row.dart';

import 'fakes.dart' show track;
import 'mock_data.dart';

Widget _app(Widget child) => MaterialApp(theme: sereneTheme(), home: Scaffold(body: child));

void main() {
  testWidgets('FoldAway closes the row over 200 ms, then says so', (t) async {
    var folded = 0;
    var folding = false;
    late StateSetter set;
    await t.pumpWidget(_app(StatefulBuilder(builder: (c, s) {
      set = s;
      return Column(children: [
        FoldAway(folding: folding, onFolded: () => folded++, child: const SizedBox(height: 100, child: Text('row'))),
        const Text('below'),
      ]);
    })));
    final top = t.getTopLeft(find.text('below')).dy;
    set(() => folding = true);
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(t.getTopLeft(find.text('below')).dy, lessThan(top)); // rows below glide up
    expect(folded, 0);
    await t.pump(const Duration(milliseconds: 150));
    expect(folded, 1);
    expect(FoldAway.duration, const Duration(milliseconds: 200));
  });

  testWidgets('RiseOnce staggers the first screenful once and never replays', (t) async {
    final rise = RiseOnce();
    Widget list(bool show) => _app(show ? ListView(children: [for (var i = 0; i < 12; i++) rise.item(i, SizedBox(height: 40, child: Text('r$i')))]) : const SizedBox());
    await t.pumpWidget(list(true));
    // At most 8 rows, the rest plain.
    expect(find.byType(SereneRise), findsNWidgets(8));
    await t.pumpAndSettle();
    await t.pumpWidget(list(false)); // go away...
    await t.pumpWidget(list(true)); // ...and come back
    expect(find.byType(SereneRise), findsNothing);
  });

  testWidgets('a shelf fling settles on the start of a card', (t) async {
    final c = ScrollController();
    await t.pumpWidget(_app(
      ShelfFade(
        child: SingleChildScrollView(
          controller: c,
          scrollDirection: Axis.horizontal,
          physics: const ShelfSnapPhysics(stride: 120),
          child: Row(children: [for (var i = 0; i < 12; i++) const SizedBox(width: 120, height: 50)]),
        ),
      ),
    ));
    expect(find.byType(ShaderMask), findsWidgets);
    await t.fling(find.byType(SingleChildScrollView), const Offset(-200, 0), 900);
    await t.pumpAndSettle();
    expect(c.offset > 0, isTrue);
    expect(c.offset % 120, closeTo(0, 0.5));
  });

  testWidgets('async view: nothing, then a skeleton after 300 ms, then the data', (t) async {
    late StateSetter set;
    AsyncValue<int> v = const AsyncLoading();
    await t.pumpWidget(_app(StatefulBuilder(builder: (c, s) {
      set = s;
      return SereneAsyncView<int>(value: v, builder: (n) => Text('data $n'));
    })));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.byType(SereneSkeletonRow), findsNothing);
    await t.pump(const Duration(milliseconds: 250));
    expect(find.byType(SereneSkeletonRow), findsWidgets);
    set(() => v = const AsyncData(7));
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(find.text('data 7'), findsOneWidget);
  });

  testWidgets('a failed section stays as a pill that tries again', (t) async {
    var tries = 0;
    await t.pumpWidget(_app(SereneAsyncView<int>(
      value: AsyncError<int>('x', StackTrace.empty),
      onRetry: () => tries++,
      builder: (n) => const Text('never'),
    )));
    expect(find.text('Couldn’t load · Try again'), findsOneWidget);
    await t.tap(find.text('Couldn’t load · Try again'));
    expect(tries, 1);
  });

  testWidgets('swiping past 40% adds to the queue and names the song', (t) async {
    t.view.physicalSize = const Size(1080, 1920);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: mockOverrides(data: MockBrowseData()),
      child: _app(SwipeSongRow(track: track('t1', 'First Light'), child: const SizedBox(height: 80, child: Text('row')))),
    ));
    await t.drag(find.text('row'), const Offset(300, 0));
    await t.pump(const Duration(milliseconds: 400));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Added First Light to the queue'), findsOneWidget);
  });

  testWidgets('removing a recent search folds its row away', (t) async {
    t.view.physicalSize = const Size(1080, 1920);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(ProviderScope(
      overrides: mockOverrides(data: MockBrowseData()),
      child: _app(const SearchPage()),
    ));
    await t.pumpAndSettle();
    expect(find.text('Recent searches'), findsOneWidget);
    // Removing a recent folds its row away.
    await t.tap(find.byWidgetPredicate((w) => w is IconCircleButton && w.tooltip == 'Remove "low tide"'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    final h = t.getSize(find.byType(FoldAway)).height;
    await t.pump(const Duration(milliseconds: 200));
    expect(t.getSize(find.byType(FoldAway)).height, lessThan(h));
  });
}
