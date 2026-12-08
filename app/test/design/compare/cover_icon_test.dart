// Fix #8: the "+" on the New playlist cover. Before: the glyph in ink2 over the painted
// north cover (its cream window swallowed it). After: a flat tint disc, ink glyph.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

Widget _page(bool after) => SereneScaffold(
      tint: SereneColors.tint,
      body: ListView(padding: EdgeInsets.only(top: SereneSpace.screenTop), children: [
        MediaRow(
          title: 'New playlist',
          cover: after
              ? const CoverArt(icon: SereneIcons.plus, gradient: SereneCovers.north)
              : const CoverArt(cover: SereneCover.north, child: SereneIcon(SereneIcons.plus, size: 44 * 88 / 96 / 1, color: SereneColors.ink2)),
        ),
      ]),
    );

void main() {
  testWidgets('new playlist cover icon before and after', (t) async {
    final before = await renderPhone(t, _page(false));
    final after = await renderPhone(t, _page(true));
    final sheet = await t.runAsync(() => sideBySide(before, after, title: 'New playlist cover (#8)', leftLabel: 'Before', rightLabel: 'After'));
    final png = await t.runAsync(() => sheet!.$1.toByteData(format: ui.ImageByteFormat.png));
    File('$screensDir/compare/cover-icon.png')
      ..createSync(recursive: true)
      ..writeAsBytesSync(png!.buffer.asUint8List());
    expect(find.byType(SereneIcon), findsOneWidget);
  });
}
