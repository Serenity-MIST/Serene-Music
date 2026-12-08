// Renders a screen at a real 360 dp phone width (720 px at dpr 2) with SereneFit,
// as the app runs on the test phone. No mockup: the output is only for looking at.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts, screensDir;

/// The app's own wrapping: theme, a status bar inset, and SereneFit scaling.
Widget phone360(Widget page, {double textScale = 1}) => MaterialApp(
  debugShowCheckedModeBanner: false,
  theme: sereneTheme(),
  builder: (context, child) {
    final mq = MediaQuery.of(context);
    return MediaQuery(
      data: mq.copyWith(textScaler: TextScaler.linear(textScale), padding: const EdgeInsets.only(top: 24), viewPadding: const EdgeInsets.only(top: 24)),
      child: SereneFit(child: child!),
    );
  },
  home: page,
);

final _boundary = GlobalKey();

/// Renders [page] 720 px wide, [height] px tall (a phone is 1600), and writes
/// build/screens/[name].png.
Future<void> render360(WidgetTester t, String name, Widget page, {double height = 1600, double textScale = 1}) async {
  await loadSereneFonts();
  t.view.physicalSize = Size(720, height);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(RepaintBoundary(key: _boundary, child: phone360(page, textScale: textScale)));
  for (var waited = Duration.zero; waited < const Duration(milliseconds: 1200); waited += const Duration(milliseconds: 100)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await t.pump(const Duration(milliseconds: 100));
  }
  final boundary = _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  debugDisableShadows = false;
  try {
    boundary.markNeedsPaint();
    await t.pump();
    final bytes = await t.runAsync(() async {
      final img = await boundary.toImage(pixelRatio: 2);
      return (await img.toByteData(format: ui.ImageByteFormat.png))!;
    });
    final f = File('$screensDir/$name.png');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(bytes!.buffer.asUint8List());
    debugPrint('$name: wrote ${f.path}');
  } finally {
    debugDisableShadows = true;
  }
}
