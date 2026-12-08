// Detail pages must fit a 360 dp phone at 1.3x text: wrap, scroll or ellipsize, never
// overflow. Flutter reports an overflow as a test failure, so each page only needs
// to build. Renders go to build/screens/detail-<page>-360.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/library_changes_provider.dart' show mixesChangedProvider, playsChangedProvider;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/pages/album_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts, screensDir;
import 'fakes.dart';

final _key = GlobalKey();

Future<void> pump360(WidgetTester tester, Widget page, FakeData data, String name) async {
  await loadSereneFonts();
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 3.0; // 360 x 800 dp
  tester.platformDispatcher.textScaleFactorTestValue = 1.3;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearAllTestValues();
  });
  await tester.pumpWidget(ProviderScope(
    overrides: [
      browseDataProvider.overrideWithValue(data),
      playsChangedProvider.overrideWithValue(0),
      mixesChangedProvider.overrideWithValue(0),
      networkKindProvider.overrideWith((ref) => Stream.value(NetworkKind.wifi)),
    ],
    child: RepaintBoundary(key: _key, child: MaterialApp(debugShowCheckedModeBanner: false, theme: sereneTheme(), home: Scaffold(body: page))),
  ));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 150));
  }
  final boundary = _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final img = await tester.runAsync(() => boundary.toImage(pixelRatio: 2));
  final bytes = await tester.runAsync(() => img!.toByteData(format: ui.ImageByteFormat.png));
  final f = File('$screensDir/detail-$name-360.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
}

void main() {
  final songs = [
    track('t1', 'A very long song title that keeps going and going past the edge'),
    track('t2', 'Drift Line', artist: 'An Artist With A Rather Long Name And Friends'),
    track('t3', 'Green Hour'),
  ];
  FakeData data({List<Mix> mixes = const []}) => FakeData(tracks: songs, mixes: mixes, liked: {'t1'}, downloaded: {'t1'});

  testWidgets('album fits 360 dp at 1.3x text', (tester) async {
    await pump360(tester, const AlbumPageView('al1'), data(), 'album');
    expect(find.byType(AlbumPageView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('artist fits 360 dp at 1.3x text', (tester) async {
    await pump360(tester, const ArtistPageView('ar1'), data(), 'artist');
    expect(find.byType(ArtistPageView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('playlist fits 360 dp at 1.3x text', (tester) async {
    await pump360(tester, const PlaylistPageView('p1'), data(), 'playlist');
    expect(find.byType(PlaylistPageView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mix fits 360 dp at 1.3x text', (tester) async {
    await pump360(tester, const MixPageView('m1'), data(mixes: [mix('m1', 'Daily Mix 1', MixKind.daily)]), 'mix');
    expect(find.byType(MixPageView), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('liked songs fits 360 dp at 1.3x text', (tester) async {
    await pump360(tester, const LikedSongsPage(), data(), 'liked');
    expect(find.byType(LikedSongsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
