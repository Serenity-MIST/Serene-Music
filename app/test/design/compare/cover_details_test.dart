// Cover details (#144-#151) and the mini player glow (#36), before and after.
// Writes build/screens/compare/cover-details.png.
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

const _lightCover = Color(0xFFF3E08A);

/// The old cover edge: one shadow, no ring.
Widget _old(Widget fill, double size) => SizedBox(
      width: size,
      height: size,
      child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: SereneShadows.cover), child: ClipOval(child: fill)),
    );

Widget _textOn(String label, Color bg) => Container(
      padding: EdgeInsets.symmetric(horizontal: dp(34), vertical: dp(22)),
      decoration: BoxDecoration(color: bg, borderRadius: SereneRadii.pill),
      child: Text('$label  ${sereneContrast(SereneColors.ink, bg).toStringAsFixed(1)}:1', style: SereneType.rowStrong),
    );

Widget _details({required bool after, required Color lightTint}) {
  final size = dp(250);
  const dark = Color(0xFF0E1216);
  Widget cover(Widget a, Widget b) => after ? a : b;
  return Container(
    color: SereneColors.ground,
    padding: EdgeInsets.fromLTRB(dp(70), dp(60), dp(70), 0),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        cover(CoverArt(color: dark, size: size, shadow: true), _old(const ColoredBox(color: dark), size)),
        cover(CoverArt(cover: SereneCover.ember, size: size, shadow: true), _old(CustomPaint(painter: CoverPainter(SereneCover.ember)), size)),
        cover(CoverArt(cover: SereneCover.artist, size: size, shadow: true, paused: true), _old(CustomPaint(painter: CoverPainter(SereneCover.artist)), size)),
      ]),
      SizedBox(height: dp(70)),
      Row(children: [
        Container(width: dp(120), height: dp(120), decoration: const BoxDecoration(color: _lightCover, shape: BoxShape.circle)),
        SizedBox(width: dp(40)),
        _textOn(after ? 'Light cover, safe tint' : 'Light cover, raw colour', after ? lightTint : _lightCover),
      ]),
    ]),
  );
}

Future<ui.Image> _stack(List<ui.Image> images, {required double width, double gap = 40, List<String> labels = const []}) async {
  const head = 70.0;
  final scaled = [for (final i in images) math.min(1.0, width / i.width)];
  var h = 0.0;
  for (var k = 0; k < images.length; k++) {
    h += head + images[k].height * scaled[k] + gap;
  }
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, width, h), Paint()..color = const Color(0xFF000000));
  var y = 0.0;
  for (var k = 0; k < images.length; k++) {
    final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Inter', fontSize: 38, fontWeight: FontWeight.w700))
      ..pushStyle(ui.TextStyle(color: SereneColors.ink))
      ..addText(k < labels.length ? labels[k] : '');
    final p = pb.build()..layout(ui.ParagraphConstraints(width: width));
    c.drawParagraph(p, Offset(24, y + 14));
    y += head;
    c.save();
    c.translate(0, y);
    c.scale(scaled[k]);
    c.drawImage(images[k], Offset.zero, Paint());
    c.restore();
    y += images[k].height * scaled[k] + gap;
  }
  return rec.endRecording().toImage(width.round(), h.round());
}

Future<ui.Image> _row(List<ui.Image> images, {double gap = 24}) async {
  final w = images.fold<double>(0, (a, i) => a + i.width) + gap * (images.length - 1);
  final h = images.map((i) => i.height).reduce(math.max).toDouble();
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF000000));
  var x = 0.0;
  for (final i in images) {
    c.drawImage(i, Offset(x, 0), Paint());
    x += i.width + gap;
  }
  return rec.endRecording().toImage(w.round(), h.round());
}

void main() {
  testWidgets('cover details and mini player glow', (t) async {
    final px = await t.runAsync(() async {
      final rec = ui.PictureRecorder();
      Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 64, 64), Paint()..color = _lightCover);
      final img = await rec.endRecording().toImage(64, 64);
      return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
    });
    final lightTint = sereneCoverColorsFromRgba(px as Uint8List).tint;
    expect(sereneContrast(SereneColors.ink, lightTint), greaterThanOrEqualTo(4.5));

    // 1. Covers, before and after.
    final before = await renderPhone(t, _details(after: false, lightTint: lightTint), statusBar: false, height: 760);
    final after = await renderPhone(t, _details(after: true, lightTint: lightTint), statusBar: false, height: 760);
    final sheet = await t.runAsync(() => sideBySide(before, after, title: 'Cover edge and text tint', leftLabel: 'Before', rightLabel: 'After: ring, two-layer shadow, safe tint'));

    // 2. Letter discs for six titles.
    const titles = ['Moon River', 'Kind of Blue', 'Rumours', 'Abbey Road', 'Nevermind', 'Éclair'];
    final letters = await renderPhone(
      t,
      Container(
        color: SereneColors.ground,
        alignment: Alignment.center,
        child: Wrap(spacing: dp(30), runSpacing: dp(30), alignment: WrapAlignment.center, children: [
          for (final s in titles) Column(mainAxisSize: MainAxisSize.min, children: [CoverArt(title: s, size: dp(250), shadow: true), SizedBox(height: dp(14)), Text(s, style: SereneType.meta)]),
        ]),
      ),
      statusBar: false,
      height: 760,
    );

    // 3. Mini player glow, four moments of one breath.
    final frames = <ui.Image>[];
    for (final ms in const [1300, 2400, 3500, 4600]) {
      frames.add(await renderPhone(
        t,
        Container(
          color: SereneColors.ground,
          alignment: Alignment.center,
          padding: EdgeInsets.symmetric(horizontal: SereneSpace.floatSide),
          child: MiniPlayer(title: 'Lantern Season', artist: 'Aoi', cover: SereneCover.lantern, tint: SereneCover.lantern.tint, progress: 0.4, glow: true),
        ),
        statusBar: false,
        height: 360,
        settle: Duration(milliseconds: ms),
      ));
    }
    final glow = await t.runAsync(() => _row(frames, gap: 24));

    final out = await t.runAsync(() => _stack(
          [sheet!.$1, letters, glow!],
          width: 3288,
          labels: ['Covers (#144 #148 #149 #150)', 'Missing cover: title discs (#151)', 'Mini player glow (#36): 1.3 s, 2.4 s, 3.5 s, 4.6 s (peak to trough)'],
        ));
    final png = await t.runAsync(() => out!.toByteData(format: ui.ImageByteFormat.png));
    File('$screensDir/compare/cover-details.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}
