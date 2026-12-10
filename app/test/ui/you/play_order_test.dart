import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/sources_list_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import '../../../tool/compare/harness.dart' show loadSereneFonts;
import 'fakes.dart';
import 'mockup_c.dart';

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 80));
  }
}

void _phone(WidgetTester t) {
  t.view.physicalSize = const Size(1080, 4000);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
}

void main() {
  setUp(() => StaggerIn.enabled = false);
  tearDown(() => StaggerIn.enabled = true);

  testWidgets('default is phone first; swapping calls setPlayOrder and changes the row', (t) async {
    await loadSereneFonts();
    _phone(t);
    final b = RealLikeBackendC();
    await t.pumpWidget(host(const SourcesListPage(), b));
    await _settle(t);
    final row = find.byKey(const Key('playOrderRow'));
    await t.ensureVisible(row);
    expect(find.text('Phone first'), findsOneWidget);

    await t.tap(row);
    await _settle(t);
    expect(find.text('Play order'), findsWidgets);
    expect(t.widget<Text>(find.descendant(of: find.byKey(const ValueKey('playOrderRow0')), matching: find.text('On this phone'))).data, 'On this phone');
    expect(find.descendant(of: find.byKey(const ValueKey('playOrderRow1')), matching: find.text('Online sources')), findsOneWidget);

    await t.tap(find.byKey(const Key('playOrderSwap')));
    await _settle(t);
    expect(b.order, api.PlayOrder.onlineFirst);
    expect(b.calls, contains('setPlayOrder:onlineFirst'));
    expect(b.settings.containsKey('play_order'), isFalse);
    expect(find.descendant(of: find.byKey(const ValueKey('playOrderRow0')), matching: find.text('Online sources')), findsOneWidget);

    await t.tap(find.text('Done'));
    await _settle(t);
    expect(find.text('Online first'), findsOneWidget);

    // Reopening shows the saved order.
    await t.tap(row);
    await _settle(t);
    expect(find.descendant(of: find.byKey(const ValueKey('playOrderRow0')), matching: find.text('Online sources')), findsOneWidget);
  });

  testWidgets('the main Music sources page has the row under Installed, and it opens the dialog', (t) async {
    await loadSereneFonts();
    _phone(t);
    final b = RealLikeBackendC()..order = api.PlayOrder.onlineFirst;
    await t.pumpWidget(host(const SourcesPage(), b));
    await _settle(t);
    final row = find.byKey(const Key('playOrderRow'));
    await t.ensureVisible(row);
    expect(find.text('Playing'), findsOneWidget);
    expect(find.text('Online first'), findsOneWidget);
    await t.tap(row);
    await _settle(t);
    expect(find.byKey(const Key('playOrderSwap')), findsOneWidget);
    expect(find.descendant(of: find.byKey(const ValueKey('playOrderRow0')), matching: find.text('Online sources')), findsOneWidget);
  });

  testWidgets('Settings > Playback has the row; it opens the same dialog and follows a swap', (t) async {
    await loadSereneFonts();
    _phone(t);
    final b = RealLikeBackendC();
    await t.pumpWidget(host(const PlaybackPage(), b));
    await _settle(t);
    final row = find.byKey(const Key('playOrderNavRow'));
    expect(row, findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Play order')), findsOneWidget);
    expect(find.descendant(of: row, matching: find.text('Phone first')), findsOneWidget);
    await t.tap(row);
    await _settle(t);
    await t.tap(find.byKey(const Key('playOrderSwap')));
    await _settle(t);
    expect(b.order, api.PlayOrder.onlineFirst);
    await t.tap(find.text('Done'));
    await _settle(t);
    expect(find.descendant(of: row, matching: find.text('Online first')), findsOneWidget);
  });

  testWidgets('a saved choice is read on start', (t) async {
    await loadSereneFonts();
    _phone(t);
    final b = RealLikeBackendC()..order = api.PlayOrder.onlineFirst;
    await t.pumpWidget(host(const SourcesListPage(), b));
    await _settle(t);
    await t.ensureVisible(find.byKey(const Key('playOrderRow')));
    expect(find.text('Online first'), findsOneWidget);

  });

}
