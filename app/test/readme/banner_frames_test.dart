// Renders the README banner frames from the app's REAL launch bloom
// (SereneBloomPainter, at the app's own pace) with the wordmark and the tagline.
//
// Skipped unless SERENE_README_RENDER=1, so normal runs and CI never touch it.
// Run it through scripts/make-readme-banner.ps1, which also builds the files.
//
// Writes to $SERENE_BANNER_FRAMES (default build/readme-banner/frames):
//   frame-0000.png ...   1280 x 480, 30 fps, one seamless loop (last frame == first)
//   still.png            the fully open frame
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../tool/compare/harness.dart';

const _w = 1280.0, _h = 480.0, _fps = 30;

// Timeline in seconds. The bloom runs at the app's own pace (0.6x, fully formed
// after SereneBoot.coldEnd); nothing here speeds it up or cuts it short.
const _bloomStart = 0.4; // the bare disc first, exactly the app's first frame
const _bloomScale = 0.6;
const _wordStart = _bloomStart + 0.25; // bloom about 40% open
const _wordDur = 0.13, _wordGap = 0.067;
const _tagStart = _wordStart + 0.05; // wordmark about 40% in
const _tagDur = 0.18;
const _exitStart = _bloomStart + 0.69 + 3.0; // 3 s hold once everything has landed
const _exitDur = 0.2; // under half the entrance, all words at once
const _foldStart = _exitStart + 0.15, _foldDur = 0.5; // bloom fades back to the bare disc
const _total = 5.2;

double _seg(double t, double start, double dur) => ((t - start) / dur).clamp(0.0, 1.0);

/// One word: blur and opacity only, no movement. [inAt] starts its arrival.
class _Word extends StatelessWidget {
  const _Word(this.text, this.style, this.t, this.inAt, this.inDur, this.blurIn);
  final String text;
  final TextStyle style;
  final double t, inAt, inDur, blurIn;

  @override
  Widget build(BuildContext context) {
    final arrive = SereneMotion.expoOut.transform(_seg(t, inAt, inDur));
    final leave = Curves.easeIn.transform(_seg(t, _exitStart, _exitDur));
    final opacity = arrive * (1 - leave);
    final sigma = blurIn * (1 - arrive) + 8 * leave;
    Widget w = Text(text, style: style);
    if (sigma > 0.01) w = ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.decal), child: w);
    return Opacity(opacity: opacity, child: w);
  }
}

class _Banner extends StatelessWidget {
  const _Banner(this.t);
  final double t;

  @override
  Widget build(BuildContext context) {
    const centre = Offset(370, 240);
    const unit = 1.55;
    final bt = (t - _bloomStart).clamp(0.0, 10.0) / _bloomScale; // the bloom's own timeline
    final fold = Curves.easeInOut.transform(_seg(t, _foldStart, _foldDur));
    final word = SereneType.wordmark.copyWith(fontSize: 120, fontWeight: FontWeight.w700, letterSpacing: 120 * -0.04, height: 1, color: SereneColors.ink);
    final music = word.copyWith(fontWeight: FontWeight.w400, color: SereneColors.ink70);
    final tag = TextStyle(fontFamily: SereneType.family, fontSize: 19, fontWeight: FontWeight.w400, letterSpacing: 19 * 0.02, height: 1, color: SereneColors.ink2);
    return ColoredBox(
      color: SereneColors.ground,
      child: Stack(children: [
        // The bloom folds back to the bare disc, so the last frame is the first frame.
        Positioned.fill(
          child: Opacity(opacity: 1 - fold, child: CustomPaint(painter: SereneBloomPainter(time: bt, centre: centre, unit: unit))),
        ),
        if (fold > 0)
          Positioned.fill(child: Opacity(opacity: fold, child: CustomPaint(painter: SereneBloomPainter(time: 0, centre: centre, unit: unit)))),
        Positioned(left: 640, top: 240 - 145, child: _Word('Serene', word, t, _wordStart, _wordDur, 6)),
        Positioned(left: 640, top: 240 - 145 + 120, child: _Word('Music', music, t, _wordStart + _wordGap, _wordDur, 6)),
        Positioned(left: 644, top: 240 + 100, child: _Word('A calm, private music player for phone and PC.', tag, t, _tagStart, _tagDur, 8)),
      ]),
    );
  }
}

void main() {
  testWidgets(
    'readme banner frames',
    (t) async {
      await loadSereneFonts();
      t.view.physicalSize = const Size(_w, _h);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final out = Platform.environment['SERENE_BANNER_FRAMES'] ?? '$appDir/build/readme-banner/frames';
      final dir = Directory(out)..createSync(recursive: true);
      for (final f in dir.listSync()) {
        f.deleteSync();
      }
      final key = GlobalKey();
      Future<void> shoot(double time, String file) async {
        await t.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: RepaintBoundary(key: key, child: _Banner(time)),
        ));
        final img = await t.runAsync(() => (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 1));
        final png = await t.runAsync(() => img!.toByteData(format: ui.ImageByteFormat.png));
        File('${dir.path}/$file').writeAsBytesSync(png!.buffer.asUint8List());
      }

      final n = (_total * _fps).round();
      for (var i = 0; i < n; i++) {
        await shoot(i / _fps, 'frame-${i.toString().padLeft(4, '0')}.png');
      }
      await shoot(_bloomStart + 0.69 + 1.5, 'still.png');
      debugPrint('banner: $n frames at $_fps fps -> ${dir.path}');
    },
    skip: Platform.environment['SERENE_README_RENDER'] != '1',
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
