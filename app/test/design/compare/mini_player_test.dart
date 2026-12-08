// A strip of mini player states. Writes build/screens/compare/mini-player.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

Widget _row(String label, Widget w) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: SereneType.caption.copyWith(color: SereneColors.ink3)),
        const SizedBox(height: 4),
        SizedBox(width: 380, child: w),
      ]),
    );

MiniPlayer _mini({String title = 'Low Tide', String artist = 'Ana', bool playing = true, bool buffering = false, bool? liked, bool heart = false}) =>
    MiniPlayer(
      title: title,
      artist: artist,
      cover: SereneCover.lowTide,
      tint: SereneColors.miniTint(SereneCover.lowTide.tint),
      progress: 0.4,
      playing: playing,
      buffering: buffering,
      liked: liked,
      onLikedChanged: heart ? (_) {} : null,
      onPlayPause: () {},
      onTap: () {},
    );

void main() {
  testWidgets('mini player strip', (t) async {
    await t.runAsync(loadSereneFonts);
    final key = GlobalKey();
    t.view.physicalSize = const Size(420, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: sereneTheme(),
      builder: (c, w) => SereneFit(child: w!),
      home: Scaffold(
        backgroundColor: SereneColors.ground,
        body: RepaintBoundary(
          key: key,
          child: ColoredBox(
            color: SereneColors.ground,
            child: SingleChildScrollView(
              child: Column(children: [
                _row('playing', _mini()),
                _row('paused', _mini(playing: false)),
                _row('long title (marquee)', _mini(title: 'A very long song title that cannot possibly fit on one line', artist: 'An artist')),
                _row('heart, not liked', _mini(heart: true, liked: false)),
                _row('heart, liked', _mini(heart: true, liked: true)),
                _row('buffering', _mini(buffering: true)),
                _row('buffering, with heart', _mini(buffering: true, heart: true, liked: true)),
                _row('buffering (same phase: one shared ticker per ring)', _mini(buffering: true)),
              ]),
            ),
          ),
        ),
      ),
    ));
    await t.pump();
    // Move each buffering ring to a different part of its turn.
    final starts = [0.0, 350.0, 700.0];
    final rings = find.byKey(const Key('miniRingHighlight')).evaluate().toList();
    expect(rings.length, 3);
    // All three tick together; show them one after another by taking time between rows is not
    // possible in a single frame, so just advance a little: they share one phase here.
    await t.pump(Duration(milliseconds: starts[1].round()));
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final png = await t.runAsync(() async {
      final img = await boundary.toImage();
      return img.toByteData(format: ui.ImageByteFormat.png);
    });
    File('$screensDir/compare/mini-player.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
  });
}
