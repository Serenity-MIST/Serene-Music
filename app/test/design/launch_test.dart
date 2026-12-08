// Fix #11: the launch animation starts exactly like the native splash (the teal
// disc, nothing else) and ends on the full logo and "Serene Music".
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../tool/compare/harness.dart';

class _Counter extends StatefulWidget {
  const _Counter();
  static int inits = 0;
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  @override
  void initState() {
    super.initState();
    _Counter.inits++;
  }

  @override
  Widget build(BuildContext context) => const Text('counter');
}

void main() {
  testWidgets('launch gate: the app underneath is not rebuilt when the gate finishes', (t) async {
    SereneLaunchGate.skipFirstFrameWait = true;
    addTearDown(() => SereneLaunchGate.skipFirstFrameWait = false);
    _Counter.inits = 0;
    await t.pumpWidget(MaterialApp(
      builder: (c, child) => SereneFit(child: child!),
      home: const SereneLaunchGate(enabled: true, child: _Counter()),
    ));
    for (var i = 0; i < 200; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(SereneLaunch), findsNothing);
    expect(_Counter.inits, 1);
  });

  test('bloom painter repaints only when its inputs change', () {
    final a = SereneBloomPainter(time: 0.5, centre: const Offset(10, 10), unit: 2);
    expect(a.shouldRepaint(SereneBloomPainter(time: 0.5, centre: const Offset(10, 10), unit: 2)), isFalse);
    expect(a.shouldRepaint(SereneBloomPainter(time: 0.51, centre: const Offset(10, 10), unit: 2)), isTrue);
  });

  testWidgets('launch: words false leaves out Serene and Music', (t) async {
    Widget at(bool words) => MaterialApp(
          builder: (c, child) => SereneFit(child: child!),
          home: SereneLaunch(time: SereneBoot.coldEnd, words: words),
        );
    await t.pumpWidget(at(true));
    expect(find.text('Music'), findsOneWidget);
    expect(find.text('S'), findsOneWidget);
    await t.pumpWidget(at(false));
    expect(find.text('Music'), findsNothing);
    expect(find.text('S'), findsNothing);
  });

  testWidgets('launch gate: starts on the disc, survives a long stall, then reveals the app', (t) async {
    // The test binding never reports the first frame as rasterized.
    SereneLaunchGate.skipFirstFrameWait = true;
    addTearDown(() => SereneLaunchGate.skipFirstFrameWait = false);
    await t.pumpWidget(MaterialApp(
      builder: (c, child) => SereneFit(child: child!),
      home: const SereneLaunchGate(enabled: true, child: Text('app')),
    ));
    double time() => t.widget<SereneLaunch>(find.byType(SereneLaunch)).time;
    // (a) right after the first pump: only the disc.
    expect(find.byType(SereneLaunch), findsOneWidget);
    expect(time(), 0);
    // Let the first frame be rasterized and the clock start.
    await t.pump(const Duration(milliseconds: 16));
    await t.pump(const Duration(milliseconds: 16));
    // (b) one huge jump moves the timeline by at most 1/30 s and doesn't end it.
    final before = time();
    await t.pump(const Duration(seconds: 3));
    expect(find.byType(SereneLaunch), findsOneWidget);
    expect(time() - before, lessThanOrEqualTo(1 / 30 + 1e-9));
    // (c) normal frames finish it and the app is left.
    for (var i = 0; i < 200; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(find.byType(SereneLaunch), findsNothing);
    expect(find.text('app'), findsOneWidget);
  });

  testWidgets('launch frames: native disc first, logo and name last', (t) async {
    await loadSereneFonts();
    t.view.physicalSize = const Size(720, 1604);
    t.view.devicePixelRatio = 2;
    addTearDown(t.view.reset);
    // The bloom is 0.6x of its original 1.15 s: formed at 0.69 s (fix #181).
    const times = [0.0, 0.12, 0.21, 0.3, 0.45, 0.6, 0.69];
    final shots = <ui.Image>[];
    for (final time in times) {
      final key = GlobalKey();
      await t.pumpWidget(MaterialApp(
        theme: sereneTheme(),
        builder: (c, child) => SereneFit(child: child!),
        home: RepaintBoundary(key: key, child: SereneLaunch(time: time)),
      ));
      final img = await t.runAsync(() => (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2 * 0.9));
      shots.add(img!);
    }
    // First frame: only the disc, 100 dp across, in the middle (as the splash).
    final first = await t.runAsync(() => shots.first.toByteData(format: ui.ImageByteFormat.rawRgba));
    Color at(int x, int y) {
      final i = (y * shots.first.width + x) * 4;
      return Color.fromARGB(255, first!.getUint8(i), first.getUint8(i + 1), first.getUint8(i + 2));
    }
    expect(at(360, 802), const Color(0xFF0A3540)); // centre: the disc
    expect(at(360 + 96, 802), const Color(0xFF0A3540)); // 48 dp out: still disc
    expect(at(360 + 104, 802), SereneColors.ground); // 52 dp out: ground
    // Sheet of all frames for the report.
    await t.runAsync(() async {
      final w = shots.first.width, h = shots.first.height;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      for (var i = 0; i < shots.length; i++) {
        c.drawImage(shots[i], Offset(i * (w + 12).toDouble(), 0), Paint());
      }
      final sheet = await rec.endRecording().toImage(shots.length * (w + 12), h);
      final png = await sheet.toByteData(format: ui.ImageByteFormat.png);
      File('$screensDir/launch-frames.png')
        ..createSync(recursive: true)
        ..writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
