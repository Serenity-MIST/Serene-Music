// v0.4.0: the action buttons under a collection header sit in ONE row (Play, Shuffle, then the
// round buttons) at 360 dp at 1.0x and 1.3x, and album rows are dimmed only when offline and
// not saved. Shots: build/screens/v040-album-row/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/collection_actions.dart';
import 'package:serene_music/ui/mobile/browse/pages/album/album_parts.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts;
import 'fakes.dart';

final _songs = [
  track('t1', 'Izono'),
  track('t2', 'Sukakude'),
  track('t3', 'Emaphupeni'),
  track('t4', 'Phumelela'),
];
final _boundary = GlobalKey();

Future<void> _pump(WidgetTester t, Widget page, FakeData data, double scale, {bool offline = false}) async {
  await loadSereneFonts();
  await t.pumpWidget(const SizedBox());
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2; // 360 dp wide
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [browseDataProvider.overrideWithValue(data), ...pumpBrowseOverrides(offline: offline)],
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

/// Runs [body] and fails if any SereneFitLabel complained.
Future<void> _noFitWarnings(WidgetTester t, Future<void> Function() body) async {
  final warns = <String>[];
  final old = debugPrint;
  debugPrint = (String? m, {int? wrapWidth}) {
    if (m != null && m.contains('SereneFitLabel')) warns.add(m);
  };
  try {
    await body();
  } finally {
    debugPrint = old;
  }
  expect(warns, isEmpty, reason: 'a header label had to shrink too far');
}

/// Every button of the strip: one row (same centre line), left to right, inside the screen.
void _expectOneRow(WidgetTester t, int buttons) {
  final strip = find.byType(CollectionActionRow);
  expect(strip, findsOneWidget);
  final all = find.descendant(of: strip, matching: find.byType(PressableSurface));
  expect(all, findsNWidgets(buttons));
  final rects = [for (var i = 0; i < buttons; i++) t.getRect(all.at(i))];
  for (final r in rects) {
    expect((r.center.dy - rects.first.center.dy).abs(), lessThan(1), reason: 'buttons share one line');
    expect(r.left, greaterThanOrEqualTo(0));
    expect(r.right, lessThanOrEqualTo(360));
  }
  for (var i = 1; i < rects.length; i++) {
    expect(rects[i].left, greaterThan(rects[i - 1].right - 0.5), reason: 'left to right, no overlap');
  }
  // The pills first, then the round ones (48 dp touch area).
  for (var i = 2; i < buttons; i++) {
    expect(rects[i].width, closeTo(48, 0.5));
    expect(rects[i].height, closeTo(48, 0.5));
  }
  expect(t.takeException(), isNull);
}

Finder _dimmed() => find.descendant(of: find.byType(AlbumTrackRow), matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.35));

void main() {
  group('Header is one row at 360 dp', () {
    for (final scale in [1.0, 1.3]) {
      testWidgets('album, ${scale}x: Play, Shuffle, heart, radio, download', (t) async {
        await _noFitWarnings(t, () async {
          await _pump(t, const AlbumPageView('al1'), FakeData(tracks: _songs), scale);
          _expectOneRow(t, 5);
          final x = [for (final k in ['actionPlay', 'actionShuffle', 'albumHeart', 'albumRadio', 'albumDownload']) t.getRect(find.byKey(Key(k))).left];
          expect([...x]..sort(), x, reason: 'order: Play, Shuffle, heart, download');
          expect(find.byKey(const Key('albumHeart')), findsOneWidget);
          expect(find.byKey(const Key('albumDownload')), findsOneWidget);
        });
      });

      testWidgets('playlist, ${scale}x: Play, Shuffle, plus', (t) async {
        await _noFitWarnings(t, () async {
          await _pump(t, const PlaylistPageView('p1'), FakeData(tracks: _songs), scale);
          _expectOneRow(t, 3);
        });
      });
    }
  });

  group('Album rows', () {
    testWidgets('online: every row is full strength, saved or not', (t) async {
      await _pump(t, const AlbumPageView('al1'), FakeData(tracks: _songs, downloaded: {'t1'}), 1.0);
      expect(find.byType(AlbumTrackRow), findsNWidgets(4));
      expect(_dimmed(), findsNothing);
    });

    testWidgets('offline: only the songs that are not saved are dimmed', (t) async {
      await _pump(t, const AlbumPageView('al1'), FakeData(tracks: _songs, downloaded: {'t1'}), 1.0, offline: true);
      expect(_dimmed(), findsNWidgets(3));
      final first = find.byType(AlbumTrackRow).first;
      expect(find.descendant(of: first, matching: find.byWidgetPredicate((w) => w is Opacity && w.opacity == 0.35)), findsNothing);
    });
  });

  group('Shots (build/screens/v040-album-row)', () {
    for (final (scale, name) in [(1.0, 'album-360'), (1.3, 'album-360-1.3x')]) {
      testWidgets('album $name', (t) async {
        await _pump(t, const AlbumPageView('al1'), FakeData(tracks: _songs, downloaded: {'t1'}), scale);
        await t.drag(find.byType(Scrollable).first, const Offset(0, -330));
        await settle(t);
        await _save(t, name);
      });
    }

    testWidgets('playlist playlist-360-1.3x', (t) async {
      await _pump(t, const PlaylistPageView('p1'), FakeData(tracks: _songs, downloaded: {'t1'}), 1.3);
      await _save(t, 'playlist-360-1.3x');
    });
  });
}

Future<void> _save(WidgetTester t, String name) async {
  final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = (await t.runAsync(() => boundary.toImage(pixelRatio: 2)))!;
  final bytes = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
  final f = File('build/screens/v040-album-row/$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}
