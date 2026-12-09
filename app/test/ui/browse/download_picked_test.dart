// v0.4.0 B1: pick songs in a list (playlist, album, library songs, Search), Download them from the
// tray in one go, and watch their rows go queued, then %, then done. Shots: build/screens/v040-b1/.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/data.dart';
import 'package:serene_music/ui/mobile/browse/download_activity.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/browse/selection/download_picked.dart';
import 'package:serene_music/ui/mobile/browse/selection/selection.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts;
import 'fakes.dart';

final _songs = [track('t1', 'First Light'), track('t2', 'Drift Line'), track('t3', 'Green Hour')];

ProviderContainer _c(WidgetTester t) => ProviderScope.containerOf(t.element(find.byType(Scaffold).first));

Future<void> _longPressSelect(WidgetTester t, String song) async {
  await t.longPress(find.text(song).last);
  await settle(t);
  await t.tap(find.text('Select'));
  await settle(t);
}

/// Picks every song in [titles] (the first through the menu, the rest by tap).
Future<void> _pick(WidgetTester t, List<String> titles) async {
  await _longPressSelect(t, titles.first);
  for (final s in titles.skip(1)) {
    await t.tap(find.text(s).last, warnIfMissed: false);
    await settle(t);
  }
}

Future<void> _download(WidgetTester t) async {
  await t.tap(find.byKey(const Key('selectionDownload')));
  await settle(t);
}

DownloadEvent _ev(DownloadEventKind k, String id, {int? done, int? total}) =>
    DownloadEvent(kind: k, trackId: id, bytesDone: done, bytesTotal: total);

List<SereneDownloadMark> _marks(WidgetTester t) => t.widgetList<SereneDownloadMark>(find.byType(SereneDownloadMark)).toList();

void main() {
  group('Download from the tray', () {
    testWidgets('3 picked songs on a playlist: downloadTracks gets those ids, selection ends, message says so', (t) async {
      final data = FakeData(tracks: _songs);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
      await _tall(t);
      await _pick(t, ['First Light', 'Drift Line', 'Green Hour']);
      expect(find.text('3 selected'), findsOneWidget);
      await _download(t);
      expect(data.calls, contains('dlTracks:[t1, t2, t3]:false'));
      expect(find.byKey(const Key('selectionTray')), findsNothing);
      expect(_c(t).read(selectionProvider), isEmpty);
      expect(find.text('Downloading 3 songs'), findsOneWidget);
    });

    testWidgets('mobile data: asks, then downloads with allowMobile true', (t) async {
      final data = FakeData(tracks: _songs)
        ..onDownloadTracks = (ids, mobile) =>
            DownloadRequestOutcome(queued: mobile ? ids.length : 0, alreadyDownloaded: 0, needsMobileConfirmation: !mobile);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
      await _tall(t);
      await _pick(t, ['First Light', 'Drift Line']);
      await _download(t);
      expect(find.text('Download over mobile data?'), findsOneWidget);
      await t.tap(find.text('Download').last);
      await settle(t);
      expect(data.calls.where((c) => c.startsWith('dlTracks')), ['dlTracks:[t1, t2]:false', 'dlTracks:[t1, t2]:true']);
      expect(find.byKey(const Key('selectionTray')), findsNothing);
      expect(find.text('Downloading 2 songs'), findsOneWidget);
    });

    testWidgets('Not now keeps the picks and asks nothing more', (t) async {
      final data = FakeData(tracks: _songs)
        ..onDownloadTracks = (ids, mobile) => const DownloadRequestOutcome(queued: 0, alreadyDownloaded: 0, needsMobileConfirmation: true);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
      await _tall(t);
      await _pick(t, ['First Light']);
      await _download(t);
      await t.tap(find.text('Not now'));
      await settle(t);
      expect(data.calls.where((c) => c.startsWith('dlTracks')), ['dlTracks:[t1]:false']);
      expect(find.text('1 selected'), findsOneWidget);
    });

    testWidgets('some already downloaded: the message adds how many', (t) async {
      final data = FakeData(tracks: _songs)
        ..onDownloadTracks = (ids, m) => const DownloadRequestOutcome(queued: 2, alreadyDownloaded: 1, needsMobileConfirmation: false);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
      await _tall(t);
      await _pick(t, ['First Light', 'Drift Line', 'Green Hour']);
      await _download(t);
      expect(find.text('Downloading 2 songs · 1 already downloaded'), findsOneWidget);
    });

    testWidgets('all already downloaded: "Already downloaded"', (t) async {
      final data = FakeData(tracks: _songs)
        ..onDownloadTracks = (ids, m) => const DownloadRequestOutcome(queued: 0, alreadyDownloaded: 3, needsMobileConfirmation: false);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
      await _tall(t);
      await _pick(t, ['First Light', 'Drift Line', 'Green Hour']);
      await _download(t);
      expect(find.text('Already downloaded'), findsOneWidget);
    });

    test('outcome words', () {
      String s(int q, int a) => downloadOutcomeText(DownloadRequestOutcome(queued: q, alreadyDownloaded: a, needsMobileConfirmation: false));
      expect(s(1, 0), 'Downloading 1 song');
      expect(s(12, 3), 'Downloading 12 songs · 3 already downloaded');
      expect(s(0, 2), 'Already downloaded');
      expect(s(0, 0), 'Nothing to download');
    });
  });

  group('Selection works on every song list', () {
    testWidgets('album page', (t) async {
      final data = FakeData(tracks: _songs);
      await pumpBrowse(t, const AlbumPageView('al1'), data: data);
      await _tall(t);
      await _pick(t, ['First Light', 'Green Hour']);
      await _download(t);
      expect(data.calls, contains('dlTracks:[t1, t3]:false'));
    });

    testWidgets('library: Liked songs', (t) async {
      final data = FakeData(tracks: _songs);
      await pumpBrowse(t, const LikedSongsPage(), data: data);
      await _tall(t);
      await _pick(t, ['Drift Line', 'Green Hour']);
      await _download(t);
      expect(data.calls, contains('dlTracks:[t2, t3]:false'));
    });

    testWidgets('library: Downloaded songs list', (t) async {
      final data = FakeData(tracks: _songs);
      await pumpBrowse(t, const DownloadedSongsPage(), data: data);
      await _tall(t);
      await _pick(t, ['First Light', 'Drift Line']);
      await _download(t);
      expect(data.calls, contains('dlTracks:[t1, t2]:false'));
    });

    testWidgets('Search results', (t) async {
      final data = FakeData(searchResult: SearchView(tracks: _songs));
      await pumpBrowse(t, const SearchPage(initialQuery: 'light'), data: data);
      await _tall(t);
      await _pick(t, ['Drift Line', 'Green Hour']);
      expect(find.text('2 selected'), findsOneWidget);
      await _download(t);
      expect(data.calls, contains('dlTracks:[t2, t3]:false'));
      expect(find.byKey(const Key('selectionTray')), findsNothing);
    });
  });

  group('Live marks', () {
    testWidgets('rows go queued, then %, then done; the done mark needs no page change', (t) async {
      final events = StreamController<DownloadEvent>.broadcast();
      addTearDown(events.close);
      final data = FakeData(tracks: _songs);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data, extra: [downloadEventsProvider.overrideWithValue(() => events.stream)]);
      expect(_marks(t), isEmpty);

      events.add(_ev(DownloadEventKind.queued, 't1'));
      await settle(t);
      expect([for (final m in _marks(t)) m.status], [SereneDownloadStatus.queued]);

      events.add(_ev(DownloadEventKind.progress, 't1', done: 40, total: 100));
      await settle(t);
      expect(_marks(t).single.status, SereneDownloadStatus.downloading);
      expect(_marks(t).single.progress, closeTo(0.4, 0.001));

      events.add(_ev(DownloadEventKind.done, 't1'));
      await settle(t);
      expect(_marks(t).single.status, SereneDownloadStatus.done);
    });
  });

  group('Add to… and the list above the tray', () {
    testWidgets('Add to… opens a centred choice: playlist or queue', (t) async {
      final data = FakeData(tracks: _songs);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
      await _tall(t);
      await _pick(t, ['First Light', 'Drift Line']);
      await t.tap(find.byKey(const Key('selectionAddTo')));
      await settle(t);
      expect(find.text('Add to playlist'), findsOneWidget);
      expect(find.text('Add to queue'), findsOneWidget);
      await t.tap(find.text('Add to queue'));
      await settle(t);
      expect(data.calls, contains('queue:[t1, t2]'));
      expect(find.byKey(const Key('selectionTray')), findsNothing);
      await t.pump(const Duration(seconds: 4));
    });

    testWidgets('on a 20-song playlist the last row scrolls fully above the tray', (t) async {
      final many = [for (var i = 1; i <= 20; i++) track('s$i', 'Song number $i')];
      final data = FakeData(tracks: many);
      await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
      t.view.physicalSize = const Size(720, 1600);
      t.view.devicePixelRatio = 2;
      await settle(t);
      _c(t).read(selectionProvider.notifier).toggle('s1');
      await settle(t);
      expect(find.byKey(const Key('selectionTray')), findsOneWidget);
      await t.scrollUntilVisible(find.text('Song number 20'), 300, scrollable: find.byType(Scrollable).first);
      await settle(t);
      final tray = t.getRect(find.byKey(const Key('selectionTray')));
      final last = t.getRect(find.text('Song number 20'));
      expect(last.bottom, lessThanOrEqualTo(tray.top));
    });
  });

  group('Tray fit', () {
    for (final scale in [1.0, 1.3]) {
      testWidgets('fits at 360 dp and $scale x text, no overflow', (t) async {
        final warns = <String>[];
        final oldPrint = debugPrint;
        debugPrint = (m, {wrapWidth}) {
          if (m != null && m.contains('SereneFitLabel')) warns.add(m);
        };
        final data = FakeData(tracks: _songs);
        await pumpBrowse(t, const PlaylistPageView('p1'), data: data);
        t.view.physicalSize = const Size(720, 1600);
        t.view.devicePixelRatio = 2;
        await _pumpScaled(t, const PlaylistPageView('p1'), data, scale);
        warns.clear(); // only the 360 dp layout counts, not the first pump at the default test size
        for (final id in ['t1', 't2', 't3']) {
          _c(t).read(selectionProvider.notifier).toggle(id);
        }
        await settle(t);
        expect(find.byKey(const Key('selectionTray')), findsOneWidget);
        expect(find.byKey(const Key('selectionAddTo')), findsOneWidget);
        expect(t.getSize(find.byKey(const Key('selectionAddTo'))).height, closeTo(56, 0.5));
        for (final label in ['Download', 'Clear']) {
          expect(find.text(label), findsOneWidget);
        }
        final tray = t.getRect(find.byKey(const Key('selectionTray')));
        expect(tray.left, greaterThanOrEqualTo(0));
        expect(tray.right, lessThanOrEqualTo(360));
        expect(tray.bottom, lessThanOrEqualTo(800));
        expect(t.takeException(), isNull);
        debugPrint = oldPrint;
        expect(warns, isEmpty, reason: warns.join('; '));
      });
    }
  });

  group('Shots (build/screens/v040-b1)', () {
    testWidgets('playlist, 360 dp, 1.0x and 1.3x, 3 picked and rows mid-download', (t) async {
      for (final (scale, name) in [(1.0, 'playlist-360'), (1.3, 'playlist-360-1.3x')]) {
        await _shot(t, name, const PlaylistPageView('p1'), FakeData(tracks: _songs), scale, midDownload: true, scrollRows: true);
      }
    });

    testWidgets('search, 360 dp, 3 picked', (t) async {
      final found = [..._songs, track('t4', 'Low Tide Echo')];
      await _shot(t, 'search-360', const SearchPage(initialQuery: 'light'), FakeData(searchResult: SearchView(tracks: found)), 1.0,
          picks: ['Drift Line', 'Green Hour', 'Low Tide Echo']);
    });
  });
}

final _boundary = GlobalKey();

Future<void> _pumpScaled(WidgetTester t, Widget page, FakeData data, double scale, {List<Override> extra = const []}) async {
  await t.pumpWidget(ProviderScope(
    overrides: [
      browseDataProvider.overrideWithValue(data),
      ..._baseOverrides,
      ...extra,
    ],
    child: MaterialApp(
      theme: sereneTheme(),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
        child: RepaintBoundary(key: _boundary, child: child!),
      ),
      home: Scaffold(body: page),
    ),
  ));
  await settle(t);
}

List<Override> get _baseOverrides => pumpBrowseOverrides();

Future<void> _shot(WidgetTester t, String name, Widget page, FakeData data, double scale, {bool midDownload = false, bool scrollRows = false, List<String>? picks}) async {
  await loadSereneFonts();
  await t.pumpWidget(const SizedBox()); // a fresh app, so no picks carry over from an earlier shot
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2; // 360 dp wide
  addTearDown(t.view.reset);
  final events = StreamController<DownloadEvent>.broadcast();
  addTearDown(events.close);
  await _pumpScaled(t, page, data, scale, extra: [downloadEventsProvider.overrideWithValue(() => events.stream)]);
  // The first through its menu; the others straight into the selection (the tray covers rows at 360 dp).
  final want = picks ?? ['First Light', 'Drift Line', 'Green Hour'];
  await _longPressSelect(t, want.first);
  final ids = {'First Light': 't1', 'Drift Line': 't2', 'Green Hour': 't3', 'Low Tide Echo': 't4'};
  for (final s in want.skip(1)) {
    _c(t).read(selectionProvider.notifier).toggle(ids[s]!);
  }
  await settle(t);
  if (midDownload) {
    events.add(_ev(DownloadEventKind.progress, 't1', done: 40, total: 100));
    events.add(_ev(DownloadEventKind.queued, 't2'));
    events.add(_ev(DownloadEventKind.done, 't3'));
    await settle(t);
  }
  // Scroll so the rows are on screen above the tray (the list ends where the tray starts).
  if (scrollRows) {
    await t.drag(find.byType(Scrollable).first, const Offset(0, -300));
    await settle(t);
  }
  final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = (await t.runAsync(() => boundary.toImage(pixelRatio: 2)))!;
  final bytes = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
  final f = File('build/screens/v040-b1/$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}

/// A tall screen, so the tray never covers the rows a test taps.
Future<void> _tall(WidgetTester t) async {
  t.view.physicalSize = const Size(1080, 4200);
  await settle(t);
}
