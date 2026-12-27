// Pictures of the app with a real theme on, to look at. Needs folders of themes:
//   SERENE_THEMES=/path/to/themes flutter test test/ui/themes/theme_shots_test.dart
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/core/player/player_providers.dart';
import 'package:serene_music/core/themes/theme_now.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/core/themes/theme_shop.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/design/theme/effects.dart';
import 'package:serene_music/design/theme/opening.dart';
import 'package:serene_music/ui/desktop/pages/pc_collection.dart';
import 'package:serene_music/ui/desktop/pc_nav.dart';
import 'package:serene_music/ui/desktop/pc_shell.dart';
import 'package:serene_music/ui/mobile/browse/browse.dart';
import 'package:serene_music/ui/mobile/browse/features/home_extras.dart' show homePinsProvider, onThisDayProvider;
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/playing_backend.dart';
import 'package:serene_music/ui/mobile/shell/shell_frame.dart';
import 'package:serene_music/ui/mobile/you/themes_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import '../../../tool/compare/harness.dart';
import '../browse/mock_data.dart';
import '../playing/fixtures.dart';

final _themes = Platform.environment['SERENE_THEMES'];
final _only = Platform.environment['SERENE_THEME'];

void main() {
  StaggerIn.enabled = false;
  final skip = _themes == null;
  FakeBackend backend() => FakeBackend()
    ..lyricsResult = calmLyrics()
    ..cands = candidateFixtures()
    ..view = queueFixture()
    ..liked = true;

  for (final name in ['hu-tao', 'furina']) {
    for (final light in [false, true]) {
      if (_only != null && _only != '$name-${light ? 'light' : 'dark'}') continue;
      final to = '$screensDir/theme-$name-${light ? 'light' : 'dark'}';

      Future<KeptTheme> wear(WidgetTester t) async {
        final dir = Directory('$_themes/$name'), p = ThemePackage.read(File('${dir.path}/theme.json').readAsStringSync());
        final kept = KeptTheme(key: name, folder: dir, package: p, link: null);
        await t.runAsync(() => ThemeNow.instance.wear(ThemeChoice(key: name, daylight: light ? ThemeDaylight.light : ThemeDaylight.dark), ThemeShop(dir), kept: kept));
        return kept;
      }

      final edge = GlobalKey();
      Future<void> pump(WidgetTester t, Widget w, Size size, double ratio) async {
        await loadSereneFonts();
        t.binding.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity_status'), (_) async => null);
        t.view.physicalSize = size;
        t.view.devicePixelRatio = ratio;
        addTearDown(t.view.reset);
        await t.pumpWidget(RepaintBoundary(key: edge, child: EffectStage(child: w)));
        for (var i = 0; i < 12; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await t.pump(const Duration(milliseconds: 100));
        }
      }

      Future<void> snap(WidgetTester t, String what, double ratio) async {
        for (var i = 0; i < 4; i++) {
          await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
          await t.pump(const Duration(milliseconds: 1));
        }
        debugDisableShadows = false;
        final b = edge.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        b.markNeedsPaint();
        await t.pump();
        final bytes = await t.runAsync(() async => (await (await b.toImage(pixelRatio: ratio)).toByteData(format: ui.ImageByteFormat.png))!);
        File('$to-$what.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes!.buffer.asUint8List());
        debugDisableShadows = true;
      }

      Widget pc(Widget home) => ProviderScope(
        overrides: [
          ...mockOverrides(),
          homePinsProvider.overrideWith((ref) async => const []),
          onThisDayProvider.overrideWith((ref) async => const []),
          playingBackendProvider.overrideWithValue(backend()),
          playerSnapshotProvider.overrideWith((ref) => Stream.value(nowPlayingSnap())),
          playerTicksProvider.overrideWithValue(const Stream.empty()),
          keptThemesProvider.overrideWith((ref) async => [ThemeNow.instance.theme.value!]),
        ],
        child: MaterialApp(debugShowCheckedModeBanner: false, theme: sereneTheme(), builder: isDesktop ? null : (_, c) => SereneFit(child: c!), home: home),
      );

      testWidgets('$to pc', (t) async {
        desktopOverride = true;
        addTearDown(() => desktopOverride = null);
        await wear(t);
        await pump(t, pc(const PcShell()), const Size(1440, 900), SereneFit.desktopScale);
        await snap(t, 'pc-home', SereneFit.desktopScale);
        ThemeEffects.instance.cue(ThemeCue.like, at: const Offset(300, 200));
        ThemeEffects.instance.cue(ThemeCue.tab, at: const Offset(200, 90));
        for (var i = 0; i < 8; i++) {
          await t.pump(const Duration(milliseconds: 40));
        }
        await snap(t, 'pc-effects', SereneFit.desktopScale);
        final n = ProviderScope.containerOf(t.element(find.byType(PcShell))).read(pcNavProvider);
        n.open(const PcLiked());
        await t.pump(const Duration(seconds: 2));
        await t.pump(const Duration(seconds: 2));
        await snap(t, 'pc-liked', SereneFit.desktopScale);
        n.open(const ThemesPage());
        await t.pump(const Duration(seconds: 2));
        await t.pump(const Duration(seconds: 2));
        await snap(t, 'pc-themes', SereneFit.desktopScale);
      }, skip: skip);

      testWidgets('$to phone', (t) async {
        await wear(t);
        const size = Size(1080, 2340);
        await pump(t, pc(ShellFrame(body: const HomePage(), miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.38), nav: SereneNavBar(index: 0, onChanged: (_) {}))), size, 3);
        await snap(t, 'phone-home', 2);
        await pump(t, pc(const Scaffold(body: NowPlayingPage())), size, 3);
        await snap(t, 'phone-playing', 2);
        await pump(t, pc(const ThemesPage()), size, 3);
        await snap(t, 'phone-themes', 2);
      }, skip: skip);

      testWidgets('$to opening', (t) async {
        final kept = await wear(t);
        for (final (what, size) in [('phone', const Size(360, 780)), ('pc', const Size(1280, 800))]) {
          final o = (await t.runAsync(() => ThemeOpening.read(kept, ThemeNow.instance.side!, size)))!;
          final times = [0.2, 0.7, 1.1, 1.5, 2.0, o.length, o.length + 0.25, o.length + 0.45, o.length + 0.7];
          final rec = ui.PictureRecorder();
          final c = Canvas(rec), k = 300 / size.height;
          for (final (i, at) in times.indexed) {
            c.save();
            c.scale(k);
            c.translate(i * size.width, 0);
            c.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF00AA66));
            o.paint(c, size, at);
            c.restore();
          }
          final bytes = await t.runAsync(() async => (await (await rec.endRecording().toImage((size.width * k * times.length).round(), 300)).toByteData(format: ui.ImageByteFormat.png))!);
          File('$to-opening-$what.png').writeAsBytesSync(bytes!.buffer.asUint8List());
        }
      }, skip: skip);
    }
  }
}
