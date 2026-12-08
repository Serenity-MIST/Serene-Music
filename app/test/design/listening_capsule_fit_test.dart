// ListeningCapsule at 360 dp wide, text 1.0x and 1.3x: the big total never runs into the
// streak disc (a clear gap stays), nothing overflows, and the capsule and disc keep the
// sizes they have with a short total. Also writes build/screens/compare/listening-capsule-1.3x.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../tool/compare/harness.dart';

const _short = '5 min';
const _totals = ['3 h 31 min', '123 h 59 min'];

Widget _app(double textScale, List<String> totals, {Key? boundary}) => MediaQuery(
      data: MediaQueryData(size: const Size(360, 800), textScaler: TextScaler.linear(textScale)),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: sereneTheme(),
        builder: (context, child) => SereneFit(child: child!),
        home: RepaintBoundary(
          key: boundary,
          child: Material(
            color: SereneColors.ground,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 24),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final v in totals)
                  Padding(
                    padding: EdgeInsets.only(bottom: dp(30)),
                    child: ListeningCapsule(label: 'All time', value: v, streakDays: 12),
                  ),
              ]),
            ),
          ),
        ),
      ),
    );

Future<void> _pump(WidgetTester t, double scale, List<String> totals, {Key? boundary}) async {
  await loadSereneFonts();
  t.view.physicalSize = const Size(360, 800);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(_app(scale, totals, boundary: boundary));
  await t.pump(const Duration(milliseconds: 100));
}

void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('capsule total keeps a gap from the disc at ${scale}x', (t) async {
      await _pump(t, scale, [_short]);
      final capsuleRef = t.getSize(find.byType(ListeningCapsule));
      final discRef = t.getSize(find.byType(StreakDisc));
      expect(t.takeException(), isNull);

      for (final total in _totals) {
        await _pump(t, scale, [total]);
        expect(t.takeException(), isNull, reason: '$total at ${scale}x overflowed');
        final value = t.getRect(find.text(total));
        final disc = t.getRect(find.byType(StreakDisc));
        // dp(30) layout units, drawn at 360/400.
        final gap = dp(30) * 360 / SereneFit.mockupWidth;
        expect(disc.left - value.right, greaterThanOrEqualTo(gap - 0.5), reason: '$total at ${scale}x: value $value, disc $disc');
        expect(t.getSize(find.byType(ListeningCapsule)), capsuleRef, reason: '$total at ${scale}x capsule size');
        expect(t.getSize(find.byType(StreakDisc)), discRef, reason: '$total at ${scale}x disc size');
      }
    });
  }

  testWidgets('after shot: 1.0x and 1.3x side by side', (t) async {
    final images = <ui.Image>[];
    for (final scale in [1.0, 1.3]) {
      final key = GlobalKey();
      await _pump(t, scale, _totals, boundary: key);
      expect(t.takeException(), isNull);
      final b = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      images.add((await t.runAsync(() => b.toImage(pixelRatio: 3)))!);
    }
    final data = await t.runAsync(() async {
      const gap = 24.0, head = 96.0;
      final w = images[0].width, h = images[0].height;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawRect(Rect.fromLTWH(0, 0, w * 2 + gap, h + head), Paint()..color = const Color(0xFF000000));
      void label(String s, double x) {
        final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Inter', fontSize: 40, fontWeight: FontWeight.w700))
          ..pushStyle(ui.TextStyle(color: SereneColors.ink))
          ..addText(s);
        c.drawParagraph(pb.build()..layout(ui.ParagraphConstraints(width: w.toDouble())), Offset(x + 20, 26));
      }

      label('Text 1.0x', 0);
      label('Text 1.3x', w + gap);
      c.drawImage(images[0], const Offset(0, head), Paint());
      c.drawImage(images[1], Offset(w + gap, head), Paint());
      final img = await rec.endRecording().toImage((w * 2 + gap).round(), (h + head).round());
      return img.toByteData(format: ui.ImageByteFormat.png);
    });
    final out = File('$screensDir/compare/listening-capsule-1.3x.png')..parent.createSync(recursive: true);
    out.writeAsBytesSync(data!.buffer.asUint8List());
    expect(out.existsSync(), isTrue);
  });
}
