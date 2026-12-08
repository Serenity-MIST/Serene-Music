@Tags(['screens'])
library;

/// Renders Now Playing on the A33 (360 x 800 dp, 1080 x 2400 px) at 1.0x and 1.3x text.
/// Writes `build/screens/playing/v030/<prefix>-360.png` and `<prefix>-360-1.3x.png`.
/// The prefix is `after` unless V030_RENDER says otherwise (the pictures from before the
/// fix were taken with V030_RENDER=before).

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';

import 'fixtures.dart';
import 'v030_support.dart';

final _boundary = GlobalKey();

Future<void> _render(WidgetTester t, String name, double textScale) async {
  await pumpPhone(t, (w) => RepaintBoundary(key: _boundary, child: w), const NowPlayingPage(), phoneBackend(), phoneSnap(), textScale: textScale);
  final bytes = await t.runAsync(() async {
    final b = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final img = await b.toImage(pixelRatio: 3);
    return (await img.toByteData(format: ui.ImageByteFormat.png))!;
  });
  final f = File('build/screens/playing/v030/$name.png')..parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes!.buffer.asUint8List());
  // ignore: avoid_print
  print('wrote ${f.path}');
}

void main() {
  setUpAll(() async {
    await loadInter();
    await loadLucide();
  });
  final prefix = Platform.environment['V030_RENDER'] ?? 'after';

  testWidgets('render 360 dp at 1.0x text', (t) => _render(t, '$prefix-360', 1));
  testWidgets('render 360 dp at 1.3x text', (t) => _render(t, '$prefix-360-1.3x', 1.3));
}
