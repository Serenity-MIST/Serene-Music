@Tags(['screens'])
@Timeout(Duration(minutes: 5))
library;

/// Screenshot harness: renders every Playing screen with the mockup fixtures at
/// 1080x1920 (device pixel ratio 2.7, 80 px status bar) and writes PNGs to
/// `app/build/screens/playing/<name>.png`.
///
/// Run alone:  flutter test test/ui/playing/screens_test.dart
/// Compare:    powershell -File test/ui/playing/side_by_side.ps1

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/calm_mode.dart';
import 'package:serene_music/ui/mobile/playing/icons.dart' show PIcon, PIcons;
import 'package:serene_music/ui/mobile/playing/car_mode.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';
import 'package:serene_music/ui/mobile/playing/playing.dart';
import 'package:serene_music/ui/mobile/playing/queue_sheet.dart';
import 'package:serene_music/ui/mobile/playing/sleep_sheet.dart';
import 'package:serene_music/ui/mobile/playing/source_sheet.dart';

import 'fixtures.dart';
import 'optional_screens.dart';

const _dpr = 2.7;
const _outDir = 'build/screens/playing';

final _boundary = GlobalKey();

void _setView(WidgetTester t) => useMockupView(t);

/// Lets async SVG decoding finish, then pumps frames (never settles: Calm
/// mode and the playing bars loop forever).
Future<void> _settle(WidgetTester t, {int frames = 12, Duration step = const Duration(milliseconds: 150)}) async {
  for (var i = 0; i < frames; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
    await t.pump(step);
  }
}

Future<void> _capture(WidgetTester t, String name) async {
  await _settle(t, frames: 4);
  await t.runAsync(() async {
    final b = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: _dpr);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(_outDir).createSync(recursive: true);
    File('$_outDir/$name.png').writeAsBytesSync(data!.buffer.asUint8List());
    // ignore: avoid_print
    print('wrote $_outDir/$name.png (${img.width}x${img.height})');
  });
}

Future<void> _show(WidgetTester t, Widget child, FakeBackend f, PlayerSnapshot snap, {bool scaffold = false}) async {
  await t.pumpWidget(RepaintBoundary(key: _boundary, child: app(child, f, snap, scaffold: scaffold)));
  await _settle(t);
}

FakeBackend _backend() => FakeBackend()
  ..lyricsResult = calmLyrics()
  ..cands = candidateFixtures()
  ..view = queueFixture()
  ..liked = true;

Future<void> _open(WidgetTester t, void Function(BuildContext) go) async {
  go(t.element(find.byType(NowPlayingPage).first));
  await _settle(t, frames: 6, step: const Duration(milliseconds: 200));
}

void main() {
  setUpAll(loadInter);

  testWidgets('now_playing', (t) async {
    _setView(t);
    await _show(t, const NowPlayingPage(), _backend(), nowPlayingSnap());
    await _capture(t, 'now_playing');
  });

  testWidgets('lyrics', (t) async {
    _setView(t);
    final f = _backend()..lyricsResult = firstLightLyrics();
    await _show(t, const NowPlayingPage(showLyrics: true), f, lyricsSnap(positionSec: lyricsScreenPositionSec));
    await _capture(t, 'lyrics');
  });

  testWidgets('calm', (t) async {
    _setView(t);
    await _show(t, const CalmModePage(animate: false), _backend()..lyricsResult = calmLyrics(), nowPlayingSnap(positionSec: 20));
    await _capture(t, 'calm');
  });

  testWidgets('mini_player', (t) async {
    _setView(t);
    final child = Container(
      color: SereneColors.ground,
      child: Stack(children: [
        Positioned(left: 40 / _dpr, top: 1560 / _dpr, width: 1000 / _dpr, child: const PlayingMiniPlayer()),
      ]),
    );
    await _show(t, child, _backend(), nowPlayingSnap());
    await _capture(t, 'mini_player');
  });

  testWidgets('car', (t) async {
    _setView(t);
    await _show(t, const CarModePage(), _backend(), carSnap());
    await _capture(t, 'car');
  });

  testWidgets('sleep', (t) async {
    _setView(t);
    final f = _backend();
    await _show(t, const NowPlayingPage(), f, sleepSnap());
    await _open(t, (c) => showSereneSheet<void>(c, builder: (_) => const SleepSheet()));
    final thirty = find.text('30 min');
    if (thirty.evaluate().isNotEmpty) await t.tap(thirty.first);
    await _capture(t, 'sleep');
  });

  testWidgets('source', (t) async {
    _setView(t);
    await _show(t, const NowPlayingPage(), _backend(), nowPlayingSnap());
    await _open(t, (c) => showSereneSheet<void>(c, builder: (_) => const SourceSheet()));
    await _capture(t, 'source');
  });

  testWidgets('queue', (t) async {
    _setView(t);
    await _show(t, const NowPlayingPage(), _backend(), queueSnap());
    await _open(t, (c) => showSereneSheet<void>(c, builder: (_) => const QueueSheet()));
    await _capture(t, 'queue');
  });

  testWidgets('alarm', (t) async {
    final build = alarmPageBuilder;
    if (build == null) {
      markTestSkipped('AlarmPage does not exist yet; see optional_screens.dart');
      return;
    }
    _setView(t);
    final f = _backend()..settings.addAll(alarmSettingFixtures());
    f.alarm = (at: DateTime(2026, 12, 8, 7), label: 'Alarm');
    await _show(t, build(), f, lyricsSnap());
    await _capture(t, 'alarm');
  });

  testWidgets('menu', (t) async {
    final open = openPlayingMenu;
    if (open == null) {
      markTestSkipped('showPlayingMenu does not exist yet; see optional_screens.dart');
      return;
    }
    _setView(t);
    await _show(t, const NowPlayingPage(), _backend(), nowPlayingSnap());
    // showPlayingMenu needs the page's ref, so open it the way a user does: tap More.
    await t.tap(find.byWidgetPredicate((w) => w is PIcon && w.icon == PIcons.more));
    await _settle(t, frames: 6, step: const Duration(milliseconds: 200));
    await _capture(t, 'menu');
  });
}

