import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import 'fakes.dart';
import 'mockup_c.dart';

class _Many extends RealLikeBackendC {
  _Many() {
    final first = plugins.first;
    plugins = [
      ...plugins,
      for (var i = 0; i < 25; i++)
        api.InstalledPlugin(id: 'src$i', name: 'Source $i', version: '1', kinds: first.kinds, provides: first.provides, settings: const [], enabled: true, installedAt: 1, updatedAt: 1),
    ];
  }
}

/// The opacity of every arriving row that is on screen now.
List<double> _shown(WidgetTester t) {
  final screen = Offset.zero & (t.view.physicalSize / t.view.devicePixelRatio);
  return [
    for (final e in find.byType(StaggerIn).evaluate())
      if (((e.renderObject! as RenderBox).localToGlobal(Offset.zero) & (e.renderObject! as RenderBox).size).overlaps(screen))
        t.widget<Opacity>(find.descendant(of: find.byWidget(e.widget), matching: find.byType(Opacity)).first).opacity,
  ];
}

void main() {
  Future<void> open(WidgetTester t) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    await t.pumpWidget(host(const SourcesPage(), _Many()));
    await t.pump();
  }

  testWidgets('the first screen arrives row by row, once', (t) async {
    await open(t);
    expect(_shown(t), everyElement(0));
    await t.pump(const Duration(milliseconds: 200));
    expect(_shown(t).first, greaterThan(_shown(t).last));
    await t.pump(const Duration(milliseconds: 1200));
    expect(_shown(t), everyElement(1));
  });

  testWidgets('scrolling never shows a blank screen: rows further down are simply there', (t) async {
    await open(t);
    await t.pump(const Duration(milliseconds: 1500));
    final list = find.byType(Scrollable).first;
    for (final way in [-1.0, 1.0]) {
      await t.fling(list, Offset(0, way * 500), 6000);
      for (var i = 0; i < 90; i++) {
        await t.pump(const Duration(milliseconds: 16));
        expect(_shown(t), isNotEmpty);
        expect(_shown(t), everyElement(1), reason: 'frame $i, way $way');
      }
    }
  });

  testWidgets('scrolling while the page still arrives ends the arrival', (t) async {
    await open(t);
    await t.pump(const Duration(milliseconds: 50));
    await t.drag(find.byType(Scrollable).first, const Offset(0, -900));
    await t.pump();
    expect(_shown(t), isNotEmpty);
    expect(_shown(t), everyElement(1));
  });
}
