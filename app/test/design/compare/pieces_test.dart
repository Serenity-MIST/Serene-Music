// Batch 1 and 2 pieces as frame strips: the heart like and unlike, the play/pause
// morph, the buffering arc, the download ring and done pop, and the fast scroll bar.
// Writes build/screens/compare/motion-pieces.png (each row is one animation, about 8 frames).
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';
import '../pieces/support.dart';

class _Step {
  _Step(this.ms, this.caption, [this.action]);
  final int ms;
  final String caption;
  final Future<void> Function()? action;
}

class _Strip {
  _Strip(this.title, this.frames, this.captions);
  final String title;
  final List<ui.Image> frames;
  final List<String> captions;
}

/// Pumps [child] on a ground-coloured square, then for every step runs its action,
/// advances [Step.ms] and takes a picture.
Future<_Strip> _record(WidgetTester t, String title, Widget child, List<_Step> steps, {double w = 120, double h = 120, bool reduced = false}) async {
  final key = GlobalKey();
  await t.pumpWidget(pieceApp(
    RepaintBoundary(key: key, child: Container(width: w, height: h, color: SereneColors.ground, alignment: Alignment.center, child: child)),
    reduced: reduced,
  ));
  final frames = <ui.Image>[];
  for (final s in steps) {
    await s.action?.call();
    await t.pump();
    if (s.ms > 0) await t.pump(Duration(milliseconds: s.ms));
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    frames.add((await t.runAsync(() => boundary.toImage(pixelRatio: 3)))!);
  }
  return _Strip(title, frames, [for (final s in steps) s.caption]);
}

Future<ui.Image> _compose(List<_Strip> strips) async {
  const pad = 24.0, labelH = 28.0, titleH = 44.0;
  double cellW(_Strip s) => s.frames.first.width.toDouble();
  double cellH(_Strip s) => s.frames.first.height.toDouble();
  final width = pad + strips.map((s) => s.frames.length * (cellW(s) + pad)).reduce((a, b) => a > b ? a : b);
  final height = pad + strips.fold<double>(0, (sum, s) => sum + titleH + cellH(s) + labelH + pad);
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, width, height), Paint()..color = SereneColors.surface);
  void text(String s, Offset at, double size, Color color, {FontWeight w = FontWeight.w400}) {
    final tp = TextPainter(text: TextSpan(text: s, style: TextStyle(fontFamily: 'Inter', fontSize: size, color: color, fontWeight: w)), textDirection: TextDirection.ltr)..layout(maxWidth: width - 2 * pad);
    tp.paint(c, at);
  }

  var y = pad;
  for (final s in strips) {
    text(s.title, Offset(pad, y), 26, SereneColors.ink, w: FontWeight.w700);
    y += titleH;
    for (var i = 0; i < s.frames.length; i++) {
      final x = pad + i * (cellW(s) + pad);
      c.drawImage(s.frames[i], Offset(x, y), Paint());
      text(s.captions[i], Offset(x, y + cellH(s) + 4), 20, SereneColors.ink2);
    }
    y += cellH(s) + labelH + pad;
  }
  return rec.endRecording().toImage(width.round(), height.round());
}

void main() {
  testWidgets('motion pieces as frame strips', (t) async {
    await loadSereneFonts();
    usePhone(t);
    final strips = <_Strip>[];

    // Heart: like (450 ms) and unlike (150 ms).
    final liked = ValueNotifier(false);
    Widget heart() => ValueListenableBuilder<bool>(valueListenable: liked, builder: (_, v, _) => SereneHeartButton(liked: v, onChanged: (_) {}, size: 40));
    strips.add(await _record(t, 'Heart: like (fill 200 ms, burst 450 ms)', heart(), [
      _Step(0, '0 ms'),
      _Step(60, '60', () async => liked.value = true),
      _Step(60, '120'),
      _Step(60, '180'),
      _Step(80, '260'),
      _Step(80, '340'),
      _Step(80, '420'),
      _Step(60, '480 done'),
    ]));
    strips.add(await _record(t, 'Heart: unlike (150 ms fade, no bounce, no burst)', heart(), [
      _Step(0, '0 ms'),
      _Step(25, '25', () async => liked.value = false),
      _Step(25, '50'),
      _Step(25, '75'),
      _Step(25, '100'),
      _Step(25, '125'),
      _Step(25, '150'),
      _Step(50, '200'),
    ]));

    // Play to pause (200 ms) on the disc.
    final playing = ValueNotifier(false);
    Widget disc() => ValueListenableBuilder<bool>(valueListenable: playing, builder: (_, v, _) => SerenePlayPauseButton(playing: v, onPressed: () {}, size: 64));
    strips.add(await _record(t, 'Play to pause (200 ms, move curve)', disc(), [
      _Step(0, '0 ms'),
      _Step(30, '30', () async => playing.value = true),
      _Step(30, '60'),
      _Step(30, '90'),
      _Step(30, '120'),
      _Step(30, '150'),
      _Step(30, '180'),
      _Step(40, '220'),
    ], w: 140, h: 140));
    strips.add(await _record(t, 'Pause to play', disc(), [
      _Step(0, '0 ms'),
      _Step(30, '30', () async => playing.value = false),
      _Step(30, '60'),
      _Step(30, '90'),
      _Step(30, '120'),
      _Step(30, '150'),
      _Step(30, '180'),
      _Step(40, '220'),
    ], w: 140, h: 140));

    // Buffering arc: appears after 300 ms, turns.
    final buffering = ValueNotifier(false);
    Widget bdisc() => ValueListenableBuilder<bool>(valueListenable: buffering, builder: (_, v, _) => SerenePlayPauseButton(playing: false, buffering: v, onPressed: () {}, size: 64));
    strips.add(await _record(t, 'Buffering arc (after 300 ms, one turn per second)', bdisc(), [
      _Step(0, '0 ms'),
      _Step(200, '200', () async => buffering.value = true),
      _Step(150, '350 shows'),
      _Step(125, '475'),
      _Step(125, '600'),
      _Step(125, '725'),
      _Step(125, '850'),
      _Step(125, '975'),
    ], w: 140, h: 140));

    // Download: the ring filling, then done.
    Widget mark(SereneDownloadStatus s, double p) => SereneDownloadMark(status: s, progress: p, markSize: SereneDownloadMarkSize.big, size: 96);
    final stage = ValueNotifier<(SereneDownloadStatus, double)>((SereneDownloadStatus.none, 0));
    Widget live() => ValueListenableBuilder(valueListenable: stage, builder: (_, v, _) => mark(v.$1, v.$2));
    strips.add(await _record(t, 'Download: none, queued, then the ring fills', live(), [
      _Step(0, 'none'),
      _Step(0, 'queued', () async => stage.value = (SereneDownloadStatus.queued, 0)),
      _Step(0, '15%', () async => stage.value = (SereneDownloadStatus.downloading, 0.15)),
      _Step(0, '35%', () async => stage.value = (SereneDownloadStatus.downloading, 0.35)),
      _Step(0, '55%', () async => stage.value = (SereneDownloadStatus.downloading, 0.55)),
      _Step(0, '75%', () async => stage.value = (SereneDownloadStatus.downloading, 0.75)),
      _Step(0, '90%', () async => stage.value = (SereneDownloadStatus.downloading, 0.9)),
    ]));
    strips.add(await _record(t, 'Download done: ring completes (100 ms), arrow pops 100, 115, 100% (250 ms)', live(), [
      _Step(0, '0 ms'),
      _Step(30, '30', () async => stage.value = (SereneDownloadStatus.done, 1)),
      _Step(35, '65 ring'),
      _Step(60, '125 pop'),
      _Step(60, '185'),
      _Step(60, '245'),
      _Step(60, '305'),
      _Step(80, '385 rest'),
    ]));

    // Fast scroll: fades in while scrolling, bubble while dragging, fades out.
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final list = SizedBox(
      width: 220,
      height: 300,
      child: SereneFastScroll(
        controller: scroll,
        itemExtent: 48,
        itemCount: 200,
        labelFor: (i) => String.fromCharCode(65 + i ~/ 10),
        child: ListView.builder(controller: scroll, itemExtent: 48, itemCount: 200, itemBuilder: (_, i) => Padding(padding: const EdgeInsets.all(12), child: Text('Song $i', style: SereneType.meta))),
      ),
    );
    late TestGesture grab;
    final thumb = find.byKey(const Key('sereneFastScrollThumb'));
    strips.add(await _record(t, 'Fast scroll: fade in, drag with bubble, fade out', list, [
      _Step(0, 'still'),
      _Step(50, 'scroll +50', () async => scroll.jumpTo(300)),
      _Step(50, '+100'),
      _Step(150, '+250 full'),
      _Step(60, 'drag', () async {
        grab = await t.startGesture(t.getCenter(thumb));
        await grab.moveBy(const Offset(0, 24));
      }),
      _Step(100, 'drag +100', () async => grab.moveBy(const Offset(0, 40))),
      _Step(100, 'drag +200', () async => grab.moveBy(const Offset(0, 40))),
      _Step(0, 'release', () async => grab.up()),
    ], w: 240, h: 320));

    final sheet = await _compose(strips);
    final png = await t.runAsync(() => sheet.toByteData(format: ui.ImageByteFormat.png));
    File('$screensDir/compare/motion-pieces.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
    // Let the fast-scroll timers run out so the test ends clean.
    await t.pump(const Duration(seconds: 2));
  });
}
