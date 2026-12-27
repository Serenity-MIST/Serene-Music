// Renders the phone screenshots for the public README, from made-up data only
// (the mockup fixtures: Mara Ellis, Drift Line, Low Tide ...). Never real phone
// captures.
//
// Skipped unless SERENE_README_RENDER=1, so CI does not run it. Run it with
// scripts/make-readme-screens.ps1, or by hand from app/:
//
//   SERENE_README_RENDER=1 flutter test test/readme/readme_screens_test.dart
//
// Each screen is drawn at 1080 x 1920 (the mockup phone, 2.7 dpr, same status bar),
// then downscaled to 540 x 960 inside a rounded phone frame with transparent
// corners, and written to docs/readme/screens/<name>.png (or SERENE_README_OUT).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/ui/desktop/pages/pc_collection.dart';
import 'package:serene_music/ui/desktop/pc_nav.dart';
import 'package:serene_music/ui/desktop/pc_shell.dart';
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart' show homePinsProvider, onThisDayProvider;
import 'package:serene_music/ui/mobile/browse/pages/home/home_shelves.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart' show sleepClockProvider;
import 'package:serene_music/ui/mobile/playing/lyrics_words.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/shell/shell_frame.dart';
import 'package:serene_music/ui/mobile/you/recap_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/stats_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/core/bridge/bridge.dart' show LyricLineWords, LyricWord;

import '../../tool/compare/harness.dart';
import '../ui/browse/mock_data.dart';
import '../ui/playing/fixtures.dart';
import '../ui/you/mockup_a.dart' as a;
import '../ui/you/mockup_c.dart' as c;

final _on = Platform.environment['SERENE_README_RENDER'] == '1';
final _out = Platform.environment['SERENE_README_OUT'] ?? '../docs/readme/screens';

const _outWidth = 540;
const _outHeight = 960;
const _corner = 48.0;

/// Draws [src] (1080 x 1920) at 540 x 960 inside a rounded phone frame: transparent
/// outside the corners, with a thin light border that shows on dark and light pages.
Future<ui.Image> _frame(ui.Image src, {double corner = _corner, int width = _outWidth, int height = _outHeight}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final size = Size(width * 1.0, height * 1.0);
  final shape = RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(corner));
  canvas.save();
  canvas.clipRRect(shape, doAntiAlias: true);
  canvas.drawImageRect(
    src,
    Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
    Offset.zero & size,
    Paint()..filterQuality = FilterQuality.high,
  );
  canvas.restore();
  canvas.drawRRect(
    shape.deflate(0.75),
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..isAntiAlias = true
      ..color = const Color(0x40FFFFFF),
  );
  return rec.endRecording().toImage(width, height);
}

Future<void> _save(WidgetTester t, String name, ui.Image img, {bool pc = false}) async {
  final framed = await t.runAsync(() => pc ? _frame(img, corner: 10, width: img.width, height: img.height) : _frame(img));
  final bytes = await t.runAsync(() => framed!.toByteData(format: ui.ImageByteFormat.png));
  final f = File('$_out/$name.png');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
  // ignore: avoid_print
  print('wrote ${f.path} (${f.lengthSync() ~/ 1024} KB)');
}

/// A Browse tab screen in the app shell, with the made-up library.
Widget _tab(Widget page, int tab, {bool offline = false, bool mini = true}) => ProviderScope(
      overrides: [
        ...mockOverrides(offline: offline),
        homePinsProvider.overrideWith((ref) async => const []),
        onThisDayProvider.overrideWith((ref) async => const []),
        homeShelfStoreProvider.overrideWithValue(_HideShelves()),
      ],
      child: ShellFrame(
        body: page,
        miniPlayer: mini ? const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.38) : null,
        nav: SereneNavBar(index: tab, onChanged: (_) {}),
      ),
    );

/// Home layout for the README: hero mixes and Jump back in first.
class _HideShelves implements HomeShelfStore {
  @override
  Future<String?> load() async => encodeShelves([
        for (final id in homeShelfIds) HomeShelfPref(id, hidden: const {'pins', 'mood', 'onthisday'}.contains(id)),
      ]);
  @override
  Future<void> save(String json) async {}
}

/// The status bar the other screens carry, drawn over a Now Playing screen.
Widget _withStatusBar(Widget screen) => Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(children: [
        Positioned.fill(child: screen),
        const Positioned(left: 0, right: 0, top: 0, child: MockStatusBar()),
      ]),
    );

FakeBackend _backend() => FakeBackend()
  ..lyricsResult = calmLyrics()
  ..cands = candidateFixtures()
  ..view = queueFixture()
  ..liked = true;

/// "I don't need to know", word by word (the line starts at 34 s).
const _words = [
  LyricLineWords(startMs: 34000, text: "I don't need to know", words: [
    LyricWord(startMs: 34000, text: 'I'),
    LyricWord(startMs: 35400, text: "don't"),
    LyricWord(startMs: 36800, text: 'need'),
    LyricWord(startMs: 38200, text: 'to'),
    LyricWord(startMs: 39600, text: 'know'),
  ]),
];

void main() {
  final skip = _on ? null : 'set SERENE_README_RENDER=1 to render the README screenshots';
  StaggerIn.enabled = false;

  Future<void> shot(WidgetTester t, String name, Widget screen, {bool offline = false, bool playing = false}) async {
    if (playing) useMockupView(t);
    final img = await renderPhone(t, screen, frame: !playing, offline: offline, settle: const Duration(milliseconds: 1500));
    await _save(t, name, img);
  }

  testWidgets('home', (t) => shot(t, 'home', _tab(const HomePage(), 0)), skip: skip != null);

  testWidgets('now-playing', (t) => shot(t, 'now-playing', _withStatusBar(app(const NowPlayingPage(), _backend(), nowPlayingSnap())), playing: true),
      skip: skip != null);

  testWidgets('lyrics', (t) async {
    final f = _backend()..lyricsResult = firstLightLyrics();
    final screen = ProviderScope(
      overrides: [
        playingBackendProvider.overrideWithValue(f),
        sleepClockProvider.overrideWithValue(() => sleepFixtureNow),
        playerSnapshotProvider.overrideWith((ref) => Stream.value(lyricsSnap(positionSec: 37))),
        lyricWordsLoaderProvider.overrideWithValue((_) async => _words),
      ],
      child: MaterialApp(debugShowCheckedModeBanner: false, theme: sereneTheme(), home: const Scaffold(body: NowPlayingPage(showLyrics: true))),
    );
    await shot(t, 'lyrics', _withStatusBar(screen), playing: true);
  }, skip: skip != null);

  testWidgets('calm', (t) => shot(t, 'calm', _withStatusBar(app(const CalmModePage(animate: false), _backend(), nowPlayingSnap(positionSec: 20))), playing: true),
      skip: skip != null);

  testWidgets('search', (t) => shot(t, 'search', _tab(const SearchPage(initialQuery: 'drift'), 1)), skip: skip != null);

  testWidgets('offline', (t) => shot(t, 'offline', _tab(const HomePage(), 0, offline: true), offline: true), skip: skip != null);

  testWidgets('profile', (t) async {
    final screen = ProviderScope(
      overrides: a.mockupOverrides(),
      child: SereneScaffold(tint: SereneColors.ground, body: const StatsPage(), nav: SereneNavBar(index: 3, onChanged: (_) {})),
    );
    await shot(t, 'profile', screen);
  }, skip: skip != null);

  testWidgets('sources', (t) => shot(t, 'sources', ProviderScope(overrides: c.mockupOverridesC(c.MockupBackendC(updateReady: false)), child: const SourcesPage())),
      skip: skip != null);

  testWidgets('recap', (t) => shot(t, 'recap', ProviderScope(overrides: a.mockupOverrides(), child: const RecapPage(year: 2026))), skip: skip != null);

  // The Windows app, in a 1280 x 800 window.
  Future<void> pcShot(WidgetTester t, String name, void Function(PcNav nav) open) async {
    desktopOverride = true;
    addTearDown(() => desktopOverride = null);
    await loadSereneFonts();
    const size = Size(1280, 800);
    t.view.physicalSize = size;
    t.view.devicePixelRatio = SereneFit.desktopScale;
    addTearDown(t.view.reset);
    final edge = GlobalKey();
    await t.pumpWidget(
      RepaintBoundary(
        key: edge,
        child: ProviderScope(
          overrides: [
            ...mockOverrides(),
            homePinsProvider.overrideWith((ref) async => const []),
            onThisDayProvider.overrideWith((ref) async => const []),
            homeShelfStoreProvider.overrideWithValue(_HideShelves()),
            playingBackendProvider.overrideWithValue(_backend()),
            playerSnapshotProvider.overrideWith((ref) => Stream.value(nowPlayingSnap())),
            playerTicksProvider.overrideWithValue(const Stream.empty()),
          ],
          child: MaterialApp(debugShowCheckedModeBanner: false, theme: sereneTheme(), home: const PcShell()),
        ),
      ),
    );
    Future<void> wait() async {
      for (var i = 0; i < 12; i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
        await t.pump(const Duration(milliseconds: 100));
      }
    }

    await wait();
    open(ProviderScope.containerOf(t.element(find.byType(PcShell))).read(pcNavProvider));
    await wait();
    debugDisableShadows = false;
    try {
      final b = edge.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      b.markNeedsPaint();
      await t.pump();
      await _save(t, name, (await t.runAsync(() => b.toImage(pixelRatio: SereneFit.desktopScale)))!, pc: true);
    } finally {
      debugDisableShadows = true;
    }
  }

  testWidgets('pc-home', (t) => pcShot(t, 'pc-home', (n) => n.togglePanel(PcPanel.queue)), skip: skip != null);
  testWidgets('pc-now-playing', (t) => pcShot(t, 'pc-now-playing', (n) => n.showNowPlaying(true)), skip: skip != null);
  testWidgets('pc-list', (t) => pcShot(t, 'pc-list', (n) => n.open(const PcLiked())), skip: skip != null);
}
