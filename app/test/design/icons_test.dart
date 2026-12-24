import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/icons.dart';

void main() {
  test('every icon has a Lucide glyph or an SVG asset', () {
    for (final icon in SereneIcons.all) {
      expect(icon.lucide != null || File(icon.asset).existsSync(), isTrue,
          reason: icon.name);
    }
    final svgOnly =
        SereneIcons.all.where((i) => i.lucide == null).map((i) => i.name);
    expect(svgOnly.toSet(), {
      'heart_cover',
      'pause',
      'play',
      'skip_previous',
      'skip_next',
      'heart_filled', 'pc_heart',
      'calm_wave',
      'pin_filled',
    });
  });

  test('the settings icon is Lucide', () {
    expect(SereneIcons.settings.lucide, LucideIcons.settings);
  });

  test('every icon has a unique name and an SVG file with currentColor', () {
    final names = SereneIcons.all.map((i) => i.name).toSet();
    expect(names.length, SereneIcons.all.length);
    for (final icon in SereneIcons.all) {
      final file = File(icon.asset);
      expect(file.existsSync(), isTrue, reason: icon.asset);
      final text = file.readAsStringSync();
      expect(text, contains('currentColor'), reason: icon.asset);
      expect(text, isNot(contains('class=')), reason: icon.asset);
      expect(text, isNot(contains('<style')), reason: icon.asset);
    }
  });

  test('every SVG file is listed in SereneIcons.all', () {
    final files = Directory('assets/icons')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.svg'))
        .map((f) => f.uri.pathSegments.last.replaceAll('.svg', ''))
        .toSet();
    expect(files, SereneIcons.all.map((i) => i.name).toSet());
  });

  test('SereneIconData compares by name', () {
    expect(const SereneIconData('home'), const SereneIconData('home'));
    expect(const SereneIconData('home').hashCode,
        const SereneIconData('home').hashCode);
    expect(const SereneIconData('home'), isNot(SereneIcons.search));
    expect(SereneIcons.home.asset, 'assets/icons/home.svg');
  });

  testWidgets('every icon loads and parses with flutter_svg', (tester) async {
    for (final icon in SereneIcons.all) {
      final picture = await tester.runAsync(
        () => vg.loadPicture(SvgAssetLoader(icon.asset), null),
      );
      expect(picture, isNotNull, reason: icon.asset);
      picture!.picture.dispose();
    }
  });

  testWidgets('every icon renders without errors', (tester) async {
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Wrap(
          children: [for (final i in SereneIcons.all) SereneIcon(i)],
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(
        const Duration(milliseconds: 300)));
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('SereneIcon uses IconTheme size and colour', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: IconTheme(
          data: IconThemeData(size: 40, color: Color(0xFFF2A541)),
          child: SereneIcon(SereneIcons.play),
        ),
      ),
    );
    final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect(svg.width, 40);
    expect(svg.height, 40);
    final loader = svg.bytesLoader as SvgAssetLoader;
    expect(loader.assetName, 'assets/icons/play.svg');
    expect(loader.theme?.currentColor, const Color(0xFFF2A541));
  });

  testWidgets('Lucide icon draws an Icon with size and colour', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: IconTheme(
          data: IconThemeData(size: 40, color: Color(0xFFF2A541)),
          child: SereneIcon(SereneIcons.settings),
        ),
      ),
    );
    expect(find.byType(SvgPicture), findsNothing);
    final icon = tester.widget<Icon>(find.byType(Icon));
    expect(icon.icon, LucideIcons.settings);
    expect(icon.size, 40);
    expect(icon.color, const Color(0xFFF2A541));
  });

  testWidgets('SereneIcon explicit size and colour win, default is 24',
      (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Column(children: [
          SereneIcon(SereneIcons.play),
          SereneIcon(SereneIcons.play,
              size: 10, color: Color(0xFF112233), semanticLabel: 'Home'),
        ]),
      ),
    );
    final svgs =
        tester.widgetList<SvgPicture>(find.byType(SvgPicture)).toList();
    expect(svgs[0].width, 24);
    expect(svgs[1].width, 10);
    expect((svgs[1].bytesLoader as SvgAssetLoader).theme?.currentColor,
        const Color(0xFF112233));
    expect(find.bySemanticsLabel('Home'), findsOneWidget);
  });
}
