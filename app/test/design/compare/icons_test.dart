// Lucide icons: before (the old SVG set) and after (Lucide) for every icon, and the
// Profile header with the settings gear.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

Future<void> _save(WidgetTester t, ui.Image img, String name) async {
  final png = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
  File('$screensDir/compare/$name.png')
    ..createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

/// One cell: old SVG, new icon, the name (kept SVG icons say so).
Widget _cell(SereneIconData i) {
  final kept = i.lucide == null;
  return SizedBox(
    width: dp(1080 / 3),
    height: dp(110),
    child: Row(children: [
      SizedBox(width: dp(16)),
      SizedBox(width: dp(60), child: Center(child: SereneIcon(SereneIconData(i.name), size: dp(48), color: SereneColors.ink2))),
      SizedBox(width: dp(10)),
      SizedBox(width: dp(60), child: Center(child: SereneIcon(i, size: dp(48), color: kept ? SereneColors.ink2 : SereneColors.ink))),
      SizedBox(width: dp(14)),
      Expanded(
        child: Text(kept ? '${i.name} (SVG)' : i.name,
            maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.copyWith(fontSize: dp(22), color: kept ? SereneColors.amber : SereneColors.ink2)),
      ),
    ]),
  );
}

Widget _header(SereneIconData settings) => SereneScaffold(
      tint: SereneColors.tint,
      body: Padding(
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(40), SereneSpace.gutter, 0),
        child: Row(children: [
          const AvatarRing(initial: 'S'),
          SizedBox(width: dp(36)),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Your name', style: SereneType.title),
              SizedBox(height: dp(8)),
              Text('Listening since March 2026', style: SereneType.meta),
            ]),
          ),
          IconCircleButton(icon: settings, onPressed: () {}),
        ]),
      ),
    );

void main() {
  testWidgets('icons before and after sheet', (t) async {
    final all = SereneIcons.all;
    final sheet = SereneScaffold(
      tint: SereneColors.tint,
      body: SingleChildScrollView(
        padding: EdgeInsets.only(top: dp(40)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: EdgeInsets.fromLTRB(dp(30), 0, dp(30), dp(20)),
            child: Text('Icons: old SVG (left) and Lucide (right)', style: SereneType.title.copyWith(fontSize: dp(34))),
          ),
          Wrap(children: [for (final i in all) _cell(i)]),
        ]),
      ),
    );
    final img = await renderPhone(t, sheet, statusBar: false, height: 3400);
    await _save(t, img, 'icons-before-after');
    expect(find.byType(SereneIcon), findsNWidgets(all.length * 2));
  });

  testWidgets('profile header gear before and after', (t) async {
    final before = await renderPhone(t, _header(const SereneIconData('settings')), statusBar: false, height: 360);
    final after = await renderPhone(t, _header(SereneIcons.settings), statusBar: false, height: 360);
    final sheet = await t.runAsync(() => sideBySide(before, after, title: 'Profile header: settings gear', leftLabel: 'Before (SVG)', rightLabel: 'After (Lucide)'));
    await _save(t, sheet!.$1, 'profile-header-icons');
    expect(find.byType(SereneIcon), findsOneWidget);
  });
}
