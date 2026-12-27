import 'package:flutter/gestures.dart' show PointerDeviceKind, kSecondaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show Track;
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/core/desktop/desktop_window.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/player/player_types.dart' show PlayerSnapshot;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/desktop/pages/pc_collection.dart';
import 'package:serene_music/ui/desktop/pages/pc_home.dart';
import 'package:serene_music/ui/desktop/pages/pc_library.dart';
import 'package:serene_music/ui/desktop/pages/pc_profile.dart';
import 'package:serene_music/ui/desktop/pages/pc_search.dart';
import 'package:serene_music/ui/desktop/pages/pc_settings.dart';
import 'package:serene_music/ui/desktop/pc_mini.dart';
import 'package:serene_music/ui/desktop/pc_nav.dart';
import 'package:serene_music/ui/desktop/pc_now_playing.dart';
import 'package:serene_music/ui/desktop/pc_panel.dart';
import 'package:serene_music/ui/desktop/pc_shell.dart';
import 'package:serene_music/ui/mobile/browse/feature_providers.dart' show songsAlreadyInPlaylistProvider;
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';

import '../browse/fakes.dart';
import '../playing/fixtures.dart' show FakeBackend;

late FakeBackend backend;

Future<void> pumpShell(WidgetTester t, {Size size = const Size(1280, 800), FakeData? data, Track? song, Stream<PlayerSnapshot>? snapshots, List<Override> more = const []}) async {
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
        playerSnapshotProvider.overrideWith((ref) => snapshots ?? Stream.value(PlayerSnapshot(track: song))),
        playerTicksProvider.overrideWithValue(const Stream.empty()),
        ...more,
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
  setUp(() => desktopOverride = true);
  tearDown(() => desktopOverride = null);

  for (final size in const [Size(800, 560), Size(960, 640), Size(1280, 800), Size(1920, 1080)]) {
    testWidgets('every main page fits a ${size.width.toInt()} wide window', (t) async {
      await pumpShell(t, size: size, song: track('t1', 'A Very Long Song Title That Goes On and On and On'));
      for (final page in const [PcLibrary(), PcLiked(), PcDownloads(), PcPlaylist('p1'), PcSearch(), PcProfile(), PcSettings(section: PcPart.pc), PcHome()]) {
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

  testWidgets('pages far behind let go of their memory, and Back brings them again where they were', (t) async {
    final songs = [for (var i = 0; i < 80; i++) track('t$i', 'Song $i')];
    await pumpShell(t, data: FakeData(lists: [fakePlaylist('p1', 'Early train')], tracks: songs, liked: {for (final s in songs) s.id}));
    nav(t).open(const PcLiked());
    await settle(t);
    ScrollPosition place() => t.stateList<ScrollableState>(find.descendant(of: find.byType(PcLiked), matching: find.byType(Scrollable))).map((s) => s.position).firstWhere((p) => p.axis == Axis.vertical);
    place().jumpTo(900);
    await settle(t);
    for (final page in const [PcLibrary(), PcPlaylist('p1'), PcSearch(), PcProfile(), PcDownloads()]) {
      nav(t).open(page);
      await settle(t);
    }
    expect(find.byType(PcLiked, skipOffstage: false), findsNothing);
    expect(find.byType(PcSearch, skipOffstage: false), findsOneWidget);
    expect(nav(t).pages, (7, 5)); // Library knows what was typed, so it stays
    for (var i = 0; i < 5; i++) {
      nav(t).back();
      await settle(t);
    }
    expect(nav(t).here!.place, PcPlace.liked);
    expect(place().pixels, 900);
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
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'search');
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

  testWidgets('a right click on a song opens its menu, and Escape closes it', (t) async {
    await pumpShell(t);
    nav(t).open(const PcLiked());
    await settle(t);
    await t.tap(find.text('First Light').first, buttons: kSecondaryButton);
    await settle(t);
    expect(find.text('Add to queue'), findsOneWidget);
    expect(find.text('Ctrl+Q'), findsOneWidget);
    await chord(t, LogicalKeyboardKey.escape);
    expect(find.text('Add to queue'), findsNothing);
    expect(nav(t).here!.place, PcPlace.liked);
  });

  /// Right click on First Light, then these lines of its menu.
  Future<void> pick(WidgetTester t, List<String> lines) async {
    nav(t).open(const PcLiked());
    await settle(t);
    await t.tap(find.text('First Light').first, buttons: kSecondaryButton);
    await settle(t);
    for (final l in lines) {
      await t.tap(find.text(l).last);
      await settle(t);
    }
  }

  testWidgets('a song that is in the playlist already is asked about first', (t) async {
    final data = FakeData(lists: [fakePlaylist('p1', 'Early train')], tracks: [track('t1', 'First Light')]);
    await pumpShell(t, data: data, more: [songsAlreadyInPlaylistProvider.overrideWithValue((_, ids) async => ids)]);
    await pick(t, ['Add to playlist', 'Early train']);
    expect(find.text('Already in Early train'), findsOneWidget);
    expect(data.calls.where((c) => c.startsWith('add')), isEmpty);
    await t.tap(find.text("Don't add"));
    await settle(t);
    expect(data.calls.where((c) => c.startsWith('add')), isEmpty);
    await pick(t, ['Add to playlist', 'Early train', 'Add anyway']);
    expect(data.calls.where((c) => c.startsWith('add')), hasLength(1));
  });

  testWidgets("a song's menu has what the phone's has", (t) async {
    await pumpShell(t);
    await pick(t, ['More']);
    for (final l in ['Start radio', 'Rate', 'Pin to Home', 'Snooze for 30 days', 'Hide song', 'Edit song info', 'Credits', 'Wrong song']) {
      expect(find.text(l), findsOneWidget, reason: l);
    }
    expect(t.takeException(), isNull);
  });

  testWidgets('the wheel glides, and quick turns add up', (t) async {
    final songs = [for (var i = 0; i < 200; i++) track('s$i', 'Song $i')];
    await pumpShell(t, data: FakeData(tracks: songs));
    nav(t).open(const PcLiked());
    await settle(t);
    final list = find.descendant(of: find.byType(PcLiked), matching: find.byType(CustomScrollView));
    final pos = t.widget<CustomScrollView>(list).controller!.position;
    final mouse = TestPointer(1, PointerDeviceKind.mouse)..hover(t.getCenter(list));
    await t.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 40));
    expect(pos.pixels, inExclusiveRange(0, 100));
    await t.sendEventToBinding(mouse.scroll(const Offset(0, 100)));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(pos.pixels, 200);
  });

  testWidgets('the new playlist window needs a name', (t) async {
    await pumpShell(t);
    await chord(t, LogicalKeyboardKey.keyN, ctrl: true);
    expect(find.text('Create'), findsOneWidget);
    await t.tap(find.text('Create'));
    await settle(t);
    expect(find.text('Create'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await settle(t);
    expect(find.text('Create'), findsNothing);
  });

  for (final words in [false, true]) {
    testWidgets('the small player fits its window ${words ? 'with' : 'without'} lyrics', (t) async {
      addTearDown(() => DesktopWindow.mini.value = false);
      await pumpShell(t, song: track('t1', 'A Very Long Song Title That Goes On and On and On'));
      DesktopWindow.mini.value = true;
      t.view.physicalSize = Size(400, words ? 220 : 148);
      await settle(t);
      if (words) {
        await t.tap(find.bySemanticsLabel('Show the lyrics'));
        await settle(t);
      }
      expect(find.byType(PcMini), findsOneWidget);
      expect(t.takeException(), isNull);
      await chord(t, LogicalKeyboardKey.space);
      expect(backend.calls, contains('playPause'));
    });
  }
}
