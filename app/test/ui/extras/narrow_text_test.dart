// The Artist page pills and the Import report rows fit a 360 dp wide phone at 1.3x text size.
// Writes build/screens/artist-360-1.3x.png and build/screens/import-report-360-1.3x.png.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show NetworkKind;
import 'package:serene_music/core/state/library_changes_provider.dart' show mixesChangedProvider, playsChangedProvider;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/extras/extras_data.dart';
import 'package:serene_music/ui/mobile/extras/import/import.dart';

import '../browse/fakes.dart';
import 'extras_test.dart' show FakeExtras, report;

Future<void> _pump(WidgetTester tester, Widget page, GlobalKey shot, {List<Override> extra = const []}) async {
  tester.view.physicalSize = const Size(1080, 2400); // 360 dp at 3x
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        playsChangedProvider.overrideWithValue(0),
        mixesChangedProvider.overrideWithValue(0),
        networkKindProvider.overrideWith((ref) => Stream.value(NetworkKind.wifi)),
        extrasDataProvider.overrideWithValue(FakeExtras()),
        ...extra,
      ],
      child: MaterialApp(
        theme: sereneTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: RepaintBoundary(key: shot, child: child!),
        ),
        home: Scaffold(body: page),
      ),
    ),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _save(WidgetTester tester, GlobalKey shot, String name) async {
  final boundary = shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final png = await tester.runAsync(() async {
    final img = await boundary.toImage();
    return img.toByteData(format: ui.ImageByteFormat.png);
  });
  File('build/screens/$name')
    ..createSync(recursive: true)
    ..writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  testWidgets('Artist page: Play, Shuffle and Follow fit at 360 dp and 1.3x text', (tester) async {
    final shot = GlobalKey();
    await _pump(tester, const ArtistPageView('ar1'), shot, extra: [browseDataProvider.overrideWithValue(FakeData())]);
    expect(tester.takeException(), isNull); // an overflow would be reported here
    for (final l in ['Play', 'Shuffle', 'Follow']) {
      final r = tester.getRect(find.text(l).first);
      expect(r.left, greaterThanOrEqualTo(0));
      expect(r.right, lessThanOrEqualTo(360));
    }
    await _save(tester, shot, 'artist-360-1.3x.png');
  });

  testWidgets('Import report: rows fit at 360 dp and 1.3x text', (tester) async {
    final shot = GlobalKey();
    await _pump(tester, ImportReportPage(report: report(warnings: ['No ISRCs'])), shot);
    expect(tester.takeException(), isNull);
    expect(find.text('Lost Song'), findsOneWidget);
    expect(find.text('Maybe Song'), findsOneWidget);
    await _save(tester, shot, 'import-report-360-1.3x.png');
  });
}
