import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

import 'fakes.dart';

/// Answers each search from [answers].
class _SlowData extends FakeData {
  _SlowData(this.answers, {this.gates = const {}});
  final Map<String, SearchView> answers;
  final Map<String, Completer<SearchView>> gates;
  final asked = <String>[];

  @override
  Future<SearchView> search(String text, {required bool offline}) {
    asked.add(text);
    final g = gates[text];
    if (g != null) return g.future;
    return Future.value(answers[text] ?? const SearchView());
  }
}

/// searchUpdates answered by hand: one controller per query, so a test sends the updates.
class _StreamData extends FakeData {
  final streams = <String, StreamController<SearchView>>{};
  final cancelled = <String>[];

  StreamController<SearchView> of(String q) => streams[q]!;

  @override
  Stream<SearchView> searchUpdates(String text) {
    final c = streams[text] = StreamController<SearchView>(onCancel: () => cancelled.add(text));
    return c.stream;
  }
}


void main() {
  testWidgets('one plugin search per settled query, none for versions', (tester) async {
    final data = _SlowData({'drift': SearchView(tracks: [track('t1', 'Drift Line')], versions: [track('v1', 'Drift Line (Remix)')])});
    await pumpBrowse(tester, const SearchPage(), data: data);
    for (final s in ['d', 'dr', 'dri', 'drift']) {
      await tester.enterText(find.byType(TextField), s);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 350));
    await settle(tester);
    expect(data.asked, ['drift']);
    // Chips and rebuilds do not search again.
    await tester.tap(find.text('Songs').first);
    await settle(tester);
    await tester.tap(find.text('All').first);
    await settle(tester);
    expect(data.asked, ['drift']);
    expect(find.text('Other versions'), findsOneWidget); // from the main results
  });

  testWidgets('local results show before the online search answers, and nothing moves when it does', (tester) async {
    final online = Completer<SearchView>();
    final data = _SlowData({}, gates: {'drift': online});
    await pumpBrowse(
      tester,
      const SearchPage(initialQuery: 'drift'),
      data: data,
      local:
        searchLocalProvider.overrideWith((ref, q) async => SearchView(tracks: [track('l1', 'Local Drift', local: true)], offline: true)),
    );
    expect(find.text('On this phone'), findsOneWidget);
    expect(find.text('Local Drift'), findsOneWidget);
    expect(find.text('Online Drift'), findsNothing); // online not here yet
    final at = tester.getTopLeft(find.text('Local Drift'));
    final headerAt = tester.getTopLeft(find.text('On this phone'));

    online.complete(SearchView(tracks: [track('t1', 'Online Drift')], albums: [album('al1', 'Low Tide')]));
    await settle(tester);
    expect(find.text('Online Drift'), findsWidgets);
    expect(tester.getTopLeft(find.text('Local Drift')), at);
    expect(tester.getTopLeft(find.text('On this phone')), headerAt);
    expect(tester.getTopLeft(find.text('Online Drift').first).dy, greaterThan(at.dy));
    expect(data.asked, ['drift']);
  });

  testWidgets('online results that arrive first stay put when local ones follow', (tester) async {
    final local = Completer<SearchView>();
    final data = _SlowData({'drift': SearchView(tracks: [track('t1', 'Online Drift')])});
    await pumpBrowse(
      tester,
      const SearchPage(initialQuery: 'drift'),
      data: data,
      local: searchLocalProvider.overrideWith((ref, q) => local.future),
    );
    final at = tester.getTopLeft(find.text('Online Drift').first);
    local.complete(SearchView(tracks: [track('l1', 'Local Drift', local: true)], offline: true));
    await settle(tester);
    expect(find.text('Local Drift'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Online Drift').first), at);
    expect(tester.getTopLeft(find.text('Local Drift')).dy, greaterThan(at.dy));
  });

  testWidgets('the skeleton shows only after 300 ms, never before', (tester) async {
    final online = Completer<SearchView>();
    final data = _SlowData({}, gates: {'drift': online});
    await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data, settleFirst: false);
    await tester.pump(const Duration(milliseconds: 250));
    expect(find.byType(SereneSkeleton), findsNothing);
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(SereneSkeleton), findsOneWidget);
    online.complete(SearchView(tracks: [track('t1', 'Online Drift')]));
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Online Drift'), findsWidgets);
  });

  group('streaming search', () {
    final localTrack = track('l1', 'Local Drift', local: true);
    Override local() => searchLocalProvider.overrideWith((ref, q) async => SearchView(tracks: [localTrack], offline: true));

    testWidgets('local results show first; a plugin update merges in without moving them', (tester) async {
      final data = _StreamData();
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data, local: local());
      data.of('drift').add(SearchView(tracks: [localTrack], pending: const ['p1', 'p2'], done: false));
      await settle(tester);
      expect(find.text('Local Drift'), findsOneWidget);
      expect(find.text('Searching online…'), findsOneWidget);
      expect(find.text('Online Drift'), findsNothing);
      final at = tester.getTopLeft(find.text('Local Drift'));
      final headerAt = tester.getTopLeft(find.text('On this phone'));

      data.of('drift').add(SearchView(
        tracks: [localTrack, track('t1', 'Online Drift')],
        albums: [album('al1', 'Low Tide')],
        pending: const ['p2'],
        done: false,
      ));
      await settle(tester);
      expect(find.text('Online Drift'), findsWidgets);
      expect(tester.getTopLeft(find.text('Local Drift')), at);
      expect(tester.getTopLeft(find.text('On this phone')), headerAt);
      expect(find.text('Searching online…'), findsOneWidget);
      final onlineAt = tester.getTopLeft(find.text('Online Drift').first);

      // The slower plugin adds more: it lands at the bottom, nothing above moves.
      data.of('drift').add(SearchView(
        tracks: [localTrack, track('t1', 'Online Drift'), track('t2', 'Late Drift')],
        albums: [album('al1', 'Low Tide')],
        pending: const [],
        done: true,
      ));
      await settle(tester);
      expect(find.text('Searching online…'), findsNothing);
      expect(find.text('More results'), findsOneWidget);
      expect(find.text('Late Drift'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Local Drift')), at);
      expect(tester.getTopLeft(find.text('Online Drift').first), onlineAt);
      expect(tester.getTopLeft(find.text('Late Drift')).dy, greaterThan(onlineAt.dy));
    });

    testWidgets('done with nothing online shows nothing extra', (tester) async {
      final data = _StreamData();
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data, local: local());
      data.of('drift').add(SearchView(tracks: [localTrack], pending: const ['p1'], done: false));
      await settle(tester);
      data.of('drift').add(SearchView(tracks: [localTrack]));
      await settle(tester);
      expect(find.text('Searching online…'), findsNothing);
      expect(find.textContaining('Couldn’t search online'), findsNothing);
      expect(find.text('Local Drift'), findsOneWidget);
    });

    testWidgets('one source fails while another answers: results stay, the pill names the source, try again re-searches', (tester) async {
      final data = _StreamData();
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data, local: local());
      data.of('drift').add(SearchView(tracks: [localTrack], pending: const ['a', 'b'], done: false));
      await settle(tester);
      data.of('drift').add(SearchView(
        tracks: [localTrack, track('t1', 'Online Drift')],
        pending: const [],
        failedSources: const ['Serene DLP'],
        done: true,
      ));
      await settle(tester);
      expect(find.text('Online Drift'), findsWidgets);
      expect(find.text('Couldn’t reach Serene DLP · Try again'), findsOneWidget);
      final first = data.of('drift');

      await tester.tap(find.text('Couldn’t reach Serene DLP · Try again'));
      await settle(tester);
      expect(identical(data.of('drift'), first), isFalse); // a new stream: the search ran again
    });

    testWidgets('several sources fail: the general pill', (tester) async {
      final data = _StreamData();
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data, local: local());
      data.of('drift').add(SearchView(tracks: [localTrack], failedSources: const ['A', 'B']));
      await settle(tester);
      expect(find.text('Local Drift'), findsOneWidget);
      expect(find.text('Couldn’t search online · Try again'), findsOneWidget);
    });

    testWidgets('no failures: no pill', (tester) async {
      final data = _StreamData();
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data, local: local());
      data.of('drift').add(SearchView(tracks: [localTrack, track('t1', 'Online Drift')]));
      await settle(tester);
      expect(find.text('Online Drift'), findsWidgets);
      expect(find.byKey(const ValueKey('search-failed-pill')), findsNothing);
      expect(find.textContaining('Couldn’t'), findsNothing);
    });

    testWidgets('a stream error keeps the local rows and shows the retry pill', (tester) async {
      final data = _StreamData();
      await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data, local: local());
      data.of('drift').addError(Exception('boom'));
      await settle(tester);
      expect(find.text('Local Drift'), findsOneWidget);
      expect(find.textContaining('Couldn’t search online'), findsOneWidget);
    });

    testWidgets('changing the text mid-stream drops the old stream', (tester) async {
      final data = _StreamData();
      await pumpBrowse(tester, const SearchPage(), data: data);
      await tester.enterText(find.byType(TextField), 'old');
      await tester.pump(const Duration(milliseconds: 350));
      expect(data.streams.keys, ['old']);
      data.of('old').add(SearchView(tracks: [track('o1', 'Older Song')], pending: const ['p1'], done: false));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'new');
      await tester.pump(const Duration(milliseconds: 350));
      await settle(tester);
      expect(data.cancelled, contains('old'));
      expect(data.streams.keys, ['old', 'new']);
      data.of('new').add(SearchView(tracks: [track('n1', 'Newer Song')]));
      await settle(tester);
      expect(find.text('Newer Song'), findsWidgets);
      expect(find.text('Older Song'), findsNothing);
    });
  });

  testWidgets('a stale query never replaces a newer one', (tester) async {
    final slow = Completer<SearchView>();
    final data = _SlowData(
      {'new': SearchView(tracks: [track('n1', 'Newer Song')])},
      gates: {'old': slow},
    );
    await pumpBrowse(tester, const SearchPage(), data: data);
    await tester.enterText(find.byType(TextField), 'old');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.enterText(find.byType(TextField), 'new');
    await tester.pump(const Duration(milliseconds: 350));
    await settle(tester);
    expect(find.text('Newer Song'), findsWidgets);

    slow.complete(SearchView(tracks: [track('o1', 'Older Song')]));
    await settle(tester);
    expect(find.text('Older Song'), findsNothing);
    expect(find.text('Newer Song'), findsWidgets);
  });

  testWidgets('typing is debounced: only the last text is searched', (tester) async {
    final data = _SlowData({'abc': SearchView(tracks: [track('t1', 'Abc Song')])});
    await pumpBrowse(tester, const SearchPage(), data: data);
    for (final s in ['a', 'ab', 'abc']) {
      await tester.enterText(find.byType(TextField), s);
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(milliseconds: 350));
    await settle(tester);
    expect(data.asked, ['abc']);
  });

  testWidgets('at most 4 album circles in the main results; the Albums chip shows all', (tester) async {
    final data = _SlowData({
      'drift': SearchView(
        tracks: [track('t1', 'Drift Line')],
        albums: [for (var i = 0; i < 12; i++) album('a$i', 'Album $i')],
      ),
    });
    await pumpBrowse(tester, const SearchPage(initialQuery: 'drift'), data: data);
    expect(find.byType(AlbumCard), findsNWidgets(4));
    await tester.tap(find.text('Albums').first);
    await settle(tester);
    expect(find.byType(AlbumCard).evaluate().length, greaterThan(4));
  });

  testWidgets('going back to the tab does not refocus the field and keeps the query', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.7;
    addTearDown(tester.view.reset);
    final data = _SlowData({'drift': SearchView(tracks: [track('t1', 'Drift Line')])});
    final index = ValueNotifier(0);
    await pumpBrowse(
      tester,
      ValueListenableBuilder<int>(
        valueListenable: index,
        builder: (_, i, _) => IndexedStack(index: i, children: const [SearchPage(initialQuery: 'drift'), SizedBox()]),
      ),
      data: data,
    );
    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).autofocus, isFalse);
    expect(tester.widget<TextField>(field).focusNode!.hasFocus, isFalse);
    await tester.tap(field);
    await tester.pump();
    final node = tester.widget<TextField>(field).focusNode!;
    expect(node.hasFocus, isTrue);

    index.value = 1;
    await settle(tester);
    expect(node.hasFocus, isFalse);
    index.value = 0;
    await settle(tester);
    expect(node.hasFocus, isFalse);
    expect(find.text('drift'), findsWidgets); // query kept
    expect(find.text('Drift Line'), findsWidgets);
  });
}
