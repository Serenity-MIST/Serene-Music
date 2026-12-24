import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show Track;
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart' show PlayerSnapshot;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/desktop/pages/pc_collection.dart';
import 'package:serene_music/ui/desktop/pages/pc_home.dart';
import 'package:serene_music/ui/desktop/pages/pc_library.dart';
import 'package:serene_music/ui/desktop/pages/pc_search.dart';
import 'package:serene_music/ui/desktop/pc_nav.dart';
import 'package:serene_music/ui/desktop/pc_now_playing.dart';
import 'package:serene_music/ui/desktop/pc_panel.dart';
import 'package:serene_music/ui/desktop/pc_shell.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';

import '../browse/fakes.dart';
import '../playing/fixtures.dart' show FakeBackend;

late FakeBackend backend;

Future<void> pumpShell(WidgetTester t, {Size size = const Size(1280, 800), FakeData? data, Track? song}) async {
  backend = FakeBackend();
  t.view.physicalSize = size;
  t.view.devicePixelRatio = SereneFit.desktopScale;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        browseDataProvider.overrideWithValue(data ?? FakeData(lists: [fakePlaylist('p1', 'Early train')], liked: {'t1'}, tracks: [track('t1', 'First Light'), track('t2', 'Slate')])),
        ...pumpBrowseOverrides(),
        playingBackendProvider.overrideWithValue(backend),
        playerSnapshotProvider.overrideWith((ref) => Stream.value(PlayerSnapshot(track: song))),
      ],
      child: MaterialApp(theme: sereneTheme(), home: const PcShell()),
    ),
  );
  await settle(t);
}

Future<void> chord(WidgetTester t, LogicalKeyboardKey key, {bool ctrl = false, bool alt = false}) async {
  if (ctrl) await t.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
  if (alt) await t.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
  await t.sendKeyEvent(key);
  if (alt) await t.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
  if (ctrl) await t.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
  await settle(t);
}

PcNav nav(WidgetTester t) => ProviderScope.containerOf(t.element(find.byType(PcShell))).read(pcNavProvider);

void main() {
  for (final size in const [Size(800, 560), Size(960, 640), Size(1280, 800), Size(1920, 1080)]) {
    testWidgets('every main page fits a ${size.width.toInt()} wide window', (t) async {
      await pumpShell(t, size: size, song: track('t1', 'A Very Long Song Title That Goes On and On and On'));
      for (final page in const [PcLibrary(), PcLiked(), PcDownloads(), PcPlaylist('p1'), PcSearch(), PcHome()]) {
        nav(t).open(page);
        await settle(t);
        expect(find.byType(page.runtimeType), findsOneWidget);
      }
      nav(t).togglePanel(PcPanel.queue);
      await settle(t);
      nav(t).togglePanel(PcPanel.lyrics);
      await settle(t);
      nav(t).showNowPlaying(true);
      await settle(t);
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('back and forward go through the pages', (t) async {
    await pumpShell(t);
    expect(nav(t).here!.place, PcPlace.home);
    await t.tap(find.text('Library').first);
    await settle(t);
    await t.tap(find.text('Liked Songs').first);
    await settle(t);
    expect(nav(t).here!.place, PcPlace.liked);
    await chord(t, LogicalKeyboardKey.arrowLeft, alt: true);
    expect(nav(t).here!.place, PcPlace.library);
    await chord(t, LogicalKeyboardKey.arrowRight, alt: true);
    expect(nav(t).here!.place, PcPlace.liked);
  });

  testWidgets('opening the page you are on does nothing', (t) async {
    await pumpShell(t);
    await t.tap(find.text('Liked Songs').first);
    await settle(t);
    await t.tap(find.text('Liked Songs').first);
    await settle(t);
    nav(t).back();
    await settle(t);
    expect(nav(t).here!.place, PcPlace.home);
  });

  testWidgets('Space plays and pauses, but types a space in the search box', (t) async {
    await pumpShell(t, song: track('t1', 'First Light'));
    await chord(t, LogicalKeyboardKey.space);
    expect(backend.calls.where((c) => c == 'playPause'), hasLength(1));
    await chord(t, LogicalKeyboardKey.keyF, ctrl: true);
    expect(nav(t).here!.place, PcPlace.search);
    await chord(t, LogicalKeyboardKey.space);
    expect(backend.calls.where((c) => c == 'playPause'), hasLength(1));
  });

  testWidgets('Escape closes Now Playing first, then the panel', (t) async {
    await pumpShell(t, song: track('t1', 'First Light'));
    nav(t).togglePanel(PcPanel.queue);
    nav(t).showNowPlaying(true);
    await settle(t);
    expect(find.byType(PcNowPlaying), findsOneWidget);
    await chord(t, LogicalKeyboardKey.escape);
    expect(nav(t).nowPlaying, isFalse);
    expect(find.byType(PcSidePanel), findsOneWidget);
    await chord(t, LogicalKeyboardKey.escape);
    expect(nav(t).panel, PcPanel.none);
  });
}
