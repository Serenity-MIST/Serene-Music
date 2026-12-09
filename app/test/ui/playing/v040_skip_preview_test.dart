@Tags(['screens'])
library;

/// Now Playing right after pressing next: the new song, 0:00, buffering, before the
/// core has answered. 360 x 800 dp, 1.0x and 1.3x text.
/// Writes `build/screens/playing/v040/skip-next-360.png` and `skip-next-360-1.3x.png`.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/player_types.dart';
import 'package:serene_music/core/player/skip_preview.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';

import 'fixtures.dart';
import 'v030_support.dart';

final _boundary = GlobalKey();

/// Muchinnchi at 0:47, then next pressed: what the screen shows at once.
PlayerSnapshot _afterNext() {
  final before = phoneSnap();
  final plan = planNext(ids: [muchinnchi.id, longNext.id], index: 0, repeatAll: false);
  expect(plan.trackId, longNext.id);
  return switchedTo(before, longNext);
}

Future<void> _render(WidgetTester t, String name, double textScale) async {
  final snap = _afterNext();
  expect(snap.position, Duration.zero);
  expect(snap.buffering, isTrue);
  await pumpPhone(t, (w) => RepaintBoundary(key: _boundary, child: w), const NowPlayingPage(), phoneBackend(), snap, textScale: textScale);
  expect(find.textContaining('cute aggression'), findsWidgets);
  expect(find.text('Muchinnchi'), findsNothing);
  expect(find.text('0:00'), findsWidgets);
  final bytes = await t.runAsync(() async {
    final b = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 3);
    return (await img.toByteData(format: ui.ImageByteFormat.png))!;
  });
  final f = File('build/screens/playing/v040/$name.png')..parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
  // ignore: avoid_print
  print('wrote ${f.path}');
}

void main() {
  setUpAll(() async {
    await loadInter();
    await loadLucide();
  });

  testWidgets('right after next: 360 dp at 1.0x text', (t) => _render(t, 'skip-next-360', 1));
  testWidgets('right after next: 360 dp at 1.3x text', (t) => _render(t, 'skip-next-360-1.3x', 1.3));
}
