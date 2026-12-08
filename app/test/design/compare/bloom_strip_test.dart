// The launch bloom, frame by frame, at 15 frames a second on a 360 x 800 phone:
// cold (the whole bloom, then the exit with Home rising under it) and warm (the flower
// only). Writes, for the user to approve:
//   build/screens/compare/bloom-cold-strip.png   bloom-warm-strip.png   (labelled sheets)
//   build/screens/compare/bloom-cold/frame-0000.png ...  bloom-warm/...  (720 x 1600,
//   15 fps, ready for a video: ffmpeg -framerate 15 -i frame-%04d.png out.mp4)
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

/// A stand-in Home: big title, a few cards, the real theme and SereneFit.
class _FakeHome extends StatelessWidget {
  const _FakeHome();
  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sereneTheme(),
        builder: (c, child) => SereneFit(child: child!),
        home: Scaffold(
          backgroundColor: SereneColors.ground,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const SizedBox(height: 16),
                Text('Good evening', style: TextStyle(fontFamily: SereneType.family, fontSize: 28, fontWeight: FontWeight.w700, color: SereneColors.ink)),
                const SizedBox(height: 20),
                for (final c in const [Color(0xFF0A3540), Color(0xFFC8262A), Color(0xFFF3D9A4), Color(0xFF8C1218)])
                  Container(
                    height: 96,
                    margin: const EdgeInsets.only(bottom: 14),
                    decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(18)),
                  ),
              ]),
            ),
          ),
        ),
      );
}

const _step = Duration(microseconds: 16667); // 1/60 s: finer than the clock's 1/30 s cap
const _perFrame = 4; // one picture every 4 steps = 1/15 s

Future<void> _record(WidgetTester t, String name, {required bool warm}) async {
  await loadSereneFonts();
  SereneLaunchGate.skipFirstFrameWait = true;
  SereneLaunchGate.played = false;
  SereneBoot.resetWarmStart();
  addTearDown(() {
    SereneLaunchGate.skipFirstFrameWait = false;
    SereneLaunchGate.played = false;
    SereneBoot.resetWarmStart();
  });
  t.view.physicalSize = const Size(720, 1600);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);

  if (warm) {
    // A first boot in this run makes the next one warm.
    await t.pumpWidget(SereneBoot(boot: () async => const SizedBox.shrink()));
    for (var i = 0; i < 90; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    await t.pumpWidget(const SizedBox.shrink());
  }

  final key = GlobalKey();
  await t.pumpWidget(RepaintBoundary(key: key, child: SereneBoot(boot: () async => const _FakeHome())));

  final overlay = find.byKey(SereneBoot.overlayKey);
  final shots = <ui.Image>[];
  final labels = <String>[];
  final dir = Directory('$screensDir/compare/$name')..createSync(recursive: true);
  for (final f in dir.listSync()) {
    f.deleteSync();
  }

  Future<void> grab(int n) async {
    final ms = (n * _perFrame * 16.667).round();
    var what = 'home';
    if (overlay.evaluate().isNotEmpty) {
      final l = t.widget<SereneLaunch>(find.byType(SereneLaunch));
      what = l.fade!.value < 1 ? 'exit, bloom ${l.time.toStringAsFixed(3)} s' : 'bloom ${l.time.toStringAsFixed(3)} s';
    }
    labels.add('#$n  ${ms.toString().padLeft(4)} ms  $what');
    final img = await t.runAsync(() => (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2));
    shots.add(img!);
    final png = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
    File('${dir.path}/frame-${n.toString().padLeft(4, '0')}.png').writeAsBytesSync(png!.buffer.asUint8List());
  }

  await grab(0);
  var n = 0;
  var after = 0; // frames shot once the overlay is gone (2 are enough)
  while (after < 2 && n < 100) {
    for (var i = 0; i < _perFrame; i++) {
      await t.pump(_step);
    }
    n++;
    await grab(n);
    if (overlay.evaluate().isEmpty) after++;
  }

  // Contact sheet, 6 pictures a row, each shrunk to 360 x 800.
  const cols = 6, cw = 360.0, ch = 800.0, gap = 12.0, head = 44.0;
  final rows = (shots.length / cols).ceil();
  final path = '$screensDir/compare/$name-strip.png';
  await t.runAsync(() async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final w = cols * (cw + gap) + gap, h = rows * (ch + head + gap) + gap;
    c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF000000));
    for (var i = 0; i < shots.length; i++) {
      final x = gap + (i % cols) * (cw + gap);
      final y = gap + (i ~/ cols) * (ch + head + gap);
      final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Inter', fontSize: 20, fontWeight: FontWeight.w700))
        ..pushStyle(ui.TextStyle(color: const Color(0xFFF4F1EA)))
        ..addText(labels[i]);
      final p = pb.build()..layout(const ui.ParagraphConstraints(width: cw));
      c.drawParagraph(p, Offset(x + 4, y + 10));
      c.drawImageRect(shots[i], Rect.fromLTWH(0, 0, shots[i].width.toDouble(), shots[i].height.toDouble()), Rect.fromLTWH(x, y + head, cw, ch),
          Paint()..filterQuality = FilterQuality.high);
    }
    final sheet = await rec.endRecording().toImage(w.round(), h.round());
    final png = await sheet.toByteData(format: ui.ImageByteFormat.png);
    File(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
  debugPrint('$name: ${shots.length} frames -> $path and ${dir.path}');
  await t.pumpWidget(const SizedBox.shrink());
}

void main() {
  testWidgets('bloom cold: every 1/15 s, through the exit', (t) => _record(t, 'bloom-cold', warm: false));
  testWidgets('bloom warm: every 1/15 s, flower only', (t) => _record(t, 'bloom-warm', warm: true));
}
