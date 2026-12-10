// SereneSkeleton, SereneLoading (300 / 300 rule), SereneEmptyState.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

Widget _app(Widget child, {bool reduced = false}) => MaterialApp(
      theme: sereneTheme(),
      home: MediaQuery(data: MediaQueryData(disableAnimations: reduced), child: Scaffold(body: child)),
    );

const _skeletonKey = Key('my-skeleton');
final _skeleton = const SizedBox(key: _skeletonKey, width: 10, height: 10);
final _skeletonFinder = find.byKey(_skeletonKey);
final _content = find.text('content');

void main() {
  group('SereneLoading.future', () {
    Widget host(Future<String> f) => _app(SereneLoading<String>.future(future: f, skeleton: _skeleton, builder: (c, d) => Text(d == 'x' ? 'content' : d)));

    testWidgets('data inside 300 ms: no skeleton at all, the content just appears', (t) async {
      final c = Completer<String>();
      await t.pumpWidget(host(c.future));
      expect(_skeletonFinder, findsNothing);
      expect(_content, findsNothing);
      await t.pump(const Duration(milliseconds: 150));
      expect(_skeletonFinder, findsNothing);
      c.complete('x');
      await t.pump();
      await t.pump();
      expect(_content, findsOneWidget);
      expect(_skeletonFinder, findsNothing);
      // The 300 ms timer was cancelled: it never shows a skeleton afterwards.
      await t.pump(const Duration(milliseconds: 500));
      expect(_skeletonFinder, findsNothing);
      expect(_content, findsOneWidget);
    });

    testWidgets('nothing for 300 ms, then the skeleton', (t) async {
      final c = Completer<String>();
      await t.pumpWidget(host(c.future));
      await t.pump(const Duration(milliseconds: 299));
      expect(_skeletonFinder, findsNothing);
      await t.pump(const Duration(milliseconds: 2));
      expect(_skeletonFinder, findsOneWidget);
      c.complete('x'); // let the test end cleanly
      await t.pumpAndSettle();
    });

    testWidgets('data just after the skeleton: it stays at least 300 ms, then fades to content over 200 ms', (t) async {
      final c = Completer<String>();
      await t.pumpWidget(host(c.future));
      await t.pump(const Duration(milliseconds: 310)); // skeleton shown at 300
      expect(_skeletonFinder, findsOneWidget);
      c.complete('x');
      await t.pump();
      await t.pump(); // data is in, skeleton has had ~10 ms
      expect(_skeletonFinder, findsOneWidget);
      expect(_content, findsNothing);
      await t.pump(const Duration(milliseconds: 250)); // 260 ms: still inside its 300 ms
      expect(_skeletonFinder, findsOneWidget);
      expect(_content, findsNothing);
      await t.pump(const Duration(milliseconds: 50)); // 310 ms: leaves
      expect(_content, findsOneWidget, reason: 'content is in, fading in');
      expect(_skeletonFinder, findsOneWidget, reason: 'skeleton is fading out');
      await t.pump(const Duration(milliseconds: 100));
      expect(_skeletonFinder, findsOneWidget);
      await t.pump(const Duration(milliseconds: 110)); // past the 200 ms fade
      expect(_skeletonFinder, findsNothing);
      expect(_content, findsOneWidget);
    });

    testWidgets('data long after the skeleton: fades straight away', (t) async {
      final c = Completer<String>();
      await t.pumpWidget(host(c.future));
      // Real frames tick all the time; step like that so the skeleton has fully faded in.
      for (var i = 0; i < 10; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(_skeletonFinder, findsOneWidget);
      c.complete('x');
      await t.pump();
      await t.pump();
      await t.pump(const Duration(milliseconds: 1));
      expect(_content, findsOneWidget);
      await t.pump(const Duration(milliseconds: 100));
      expect(_skeletonFinder, findsOneWidget, reason: 'still cross-fading at 100 ms');
      await t.pump(const Duration(milliseconds: 150));
      expect(_skeletonFinder, findsNothing);
    });

    testWidgets('an error shows errorBuilder', (t) async {
      final c = Completer<String>();
      await t.pumpWidget(_app(SereneLoading<String>.future(
        future: c.future,
        skeleton: _skeleton,
        builder: (c, d) => Text(d),
        errorBuilder: (c, e) => const Text('oops'),
      )));
      c.completeError(StateError('x'));
      await t.pump();
      await t.pump();
      expect(find.text('oops'), findsOneWidget);
    });

    testWidgets('a refresh behind content never swaps it for a skeleton', (t) async {
      final first = Completer<String>();
      final second = Completer<String>();
      Widget build(Future<String> f) => _app(SereneLoading<String>.future(future: f, skeleton: _skeleton, builder: (c, d) => Text(d)));
      await t.pumpWidget(build(first.future));
      first.complete('one');
      await t.pump();
      await t.pump();
      expect(find.text('one'), findsOneWidget);
      await t.pumpWidget(build(second.future));
      await t.pump(const Duration(milliseconds: 700));
      expect(find.text('one'), findsOneWidget, reason: 'old rows stay while the new load runs');
      expect(_skeletonFinder, findsNothing);
      second.complete('two');
      await t.pump();
      await t.pump();
      expect(find.text('two'), findsOneWidget);
    });
  });

  group('SereneLoading.flag', () {
    testWidgets('loading flag follows the same 300 / 300 rule', (t) async {
      Widget build(bool loading) => _app(SereneLoading<void>.flag(loading: loading, skeleton: _skeleton, builder: (c) => const Text('content')));
      await t.pumpWidget(build(true));
      await t.pump(const Duration(milliseconds: 350));
      expect(_skeletonFinder, findsOneWidget);
      await t.pumpWidget(build(false));
      await t.pump(const Duration(milliseconds: 100)); // skeleton at ~100 ms of its 300
      expect(_skeletonFinder, findsOneWidget);
      expect(_content, findsNothing);
      await t.pump(const Duration(milliseconds: 250));
      expect(_content, findsOneWidget);
      await t.pumpAndSettle();
      expect(_skeletonFinder, findsNothing);
    });

    testWidgets('not loading at the start shows the content at once', (t) async {
      await t.pumpWidget(_app(SereneLoading<void>.flag(loading: false, skeleton: _skeleton, builder: (c) => const Text('content'))));
      expect(_content, findsOneWidget);
    });

    testWidgets('quick flag: no skeleton', (t) async {
      Widget build(bool loading) => _app(SereneLoading<void>.flag(loading: loading, skeleton: _skeleton, builder: (c) => const Text('content')));
      await t.pumpWidget(build(true));
      await t.pump(const Duration(milliseconds: 100));
      await t.pumpWidget(build(false));
      expect(_content, findsOneWidget);
      expect(_skeletonFinder, findsNothing);
      await t.pump(const Duration(milliseconds: 600));
      expect(_skeletonFinder, findsNothing);
    });
  });

  group('SereneSkeleton', () {
    testWidgets('one shader mask and one animation for a whole group of rows', (t) async {
      await t.pumpWidget(_app(const SereneSkeleton(child: Column(children: [SereneSkeletonRow(), SereneSkeletonRow(), SereneSkeletonRow(), SereneSkeletonTile()]))));
      expect(find.descendant(of: find.byType(SereneSkeleton), matching: find.byType(ShaderMask)), findsOneWidget);
      await t.pump(const Duration(milliseconds: 100));
      expect(t.hasRunningAnimations, isTrue);
    });

    testWidgets('the sweep takes 1.5 s and repeats', (t) async {
      await t.pumpWidget(_app(const SereneSkeleton(child: SereneSkeletonRow())));
      expect(SereneSkeleton.sweep, const Duration(milliseconds: 1500));
      await t.pump(const Duration(milliseconds: 3100));
      expect(t.hasRunningAnimations, isTrue, reason: 'still sweeping after two passes');
    });

    testWidgets('remove animations: no sweep', (t) async {
      await t.pumpWidget(_app(const SereneSkeleton(child: SereneSkeletonRow()), reduced: true));
      await t.pump(const Duration(milliseconds: 100));
      expect(t.hasRunningAnimations, isFalse);
    });

    testWidgets('rows are 64 dp tall with a round 48 dp cover; compact rows 56 dp', (t) async {
      await t.pumpWidget(_app(const SereneSkeleton(child: Column(children: [SereneSkeletonRow(), SereneSkeletonRow(compact: true)]))));
      final rows = find.byType(SereneSkeletonRow);
      expect(t.getSize(rows.at(0)).height, 64);
      expect(t.getSize(rows.at(1)).height, 56);
      final circle = find.descendant(of: rows.at(0), matching: find.byWidgetPredicate((w) => w is DecoratedBox && (w.decoration as BoxDecoration).shape == BoxShape.circle));
      expect(t.getSize(circle), const Size(48, 48));
    });

    testWidgets('tiles are a 56 dp pill', (t) async {
      await t.pumpWidget(_app(const SereneSkeleton(child: SereneSkeletonTile())));
      expect(t.getSize(find.byType(SereneSkeletonTile)).height, 56);
    });

    testWidgets('hidden from screen readers', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(_app(const SereneSkeleton(child: SereneSkeletonRow())));
      expect(find.descendant(of: find.byType(SereneSkeleton), matching: find.byType(ExcludeSemantics)), findsWidgets);
      h.dispose();
    });

    testWidgets('a shape on its own is a plain faint fill (no group needed)', (t) async {
      await t.pumpWidget(_app(const Center(child: SereneSkeletonShape.bar(width: 100, height: 10))));
      final box = t.widget<DecoratedBox>(find.descendant(of: find.byType(SereneSkeletonShape), matching: find.byType(DecoratedBox)));
      final colour = (box.decoration as BoxDecoration).color!;
      expect(colour.a, closeTo(0.04, 0.005));
    });
  });

  group('SereneEmptyState', () {
    testWidgets('a line of text, one button, a blossom that drifts once and stops', (t) async {
      var pressed = 0;
      await t.pumpWidget(_app(SereneEmptyState(message: 'No downloads yet. Find something to keep.', actionLabel: 'Browse', onAction: () => pressed++)));
      expect(find.text('No downloads yet. Find something to keep.'), findsOneWidget);
      expect(find.text('Browse'), findsOneWidget);
      final petal = find.byKey(const Key('emptyStatePetal'));
      expect(petal, findsOneWidget);
      Offset pos() => t.getTopLeft(petal);
      await t.pump();
      final early = pos();
      await t.pump(const Duration(milliseconds: 200));
      final mid = pos();
      expect(mid, isNot(early), reason: 'the petal moves');
      await t.pump(const Duration(milliseconds: 1100));
      final done = pos();
      expect(t.hasRunningAnimations, isFalse, reason: 'it stopped for good');
      await t.pump(const Duration(seconds: 2));
      expect(pos(), done, reason: 'and never moves again');
      await t.tap(find.text('Browse'));
      expect(pressed, 1);
    });

    testWidgets('the petal is excluded from semantics', (t) async {
      final h = t.ensureSemantics();
      await t.pumpWidget(_app(SereneEmptyState(message: 'Nothing here', actionLabel: 'Go', onAction: () {})));
      await t.pumpAndSettle();
      expect(find.descendant(of: find.byType(SereneEmptyState), matching: find.byType(ExcludeSemantics)), findsWidgets);
      expect(find.bySemanticsLabel('Nothing here'), findsOneWidget);
      h.dispose();
    });

    testWidgets('without an action there is no button; remove animations: petal at rest at once', (t) async {
      await t.pumpWidget(_app(const SereneEmptyState(message: 'Nothing here'), reduced: true));
      expect(find.byType(PrimaryButton), findsNothing);
      expect(t.hasRunningAnimations, isFalse);
    });
  });
}
