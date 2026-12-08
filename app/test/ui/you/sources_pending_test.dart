import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';
import 'package:serene_music/ui/mobile/you/sources_list_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/sources_parts.dart';

import 'fakes.dart';
import 'mockup_c.dart';

Future<void> _settle(WidgetTester t, [int ms = 60, int n = 6]) async {
  for (var i = 0; i < n; i++) {
    await t.pump(Duration(milliseconds: ms));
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

  for (final (name, page) in [('Music sources', const SourcesPage()), ('Sources list', const SourcesListPage())]) {
    testWidgets('$name: pending sources show a calm getting-your-sources state', (t) async {
      _phone(t);
      final b = RealLikeBackendC()..pending = ['archive-org', 'serene.dlp'];
      await t.pumpWidget(host(page, b));
      await _settle(t);
      expect(find.text('Getting your sources…'), findsOneWidget);
      expect(find.byKey(const ValueKey('pending:archive-org')), findsOneWidget);
      expect(find.byKey(const ValueKey('pending:serene.dlp')), findsOneWidget);
      expect(find.text('Internet Archive (example)'), findsWidgets);
      expect(find.text('Serene DLP'), findsWidgets);
      expect(find.textContaining(RegExp('error|wrong|retry|failed', caseSensitive: false)), findsNothing);
      await t.pumpWidget(const SizedBox());
      await t.pump(pendingPoll * 2);
    });

    testWidgets('$name: no empty state or Installed header while only pending sources exist', (t) async {
      _phone(t);
      final b = RealLikeBackendC()
        ..plugins = []
        ..pending = ['serene.dlp'];
      await t.pumpWidget(host(page, b));
      await _settle(t);
      expect(find.text('Getting your sources…'), findsOneWidget);
      expect(find.textContaining('No music source yet'), findsNothing);
      expect(find.textContaining('No sources yet'), findsNothing);
      expect(find.textContaining('Installed'), findsNothing);
      b.pending = const [];
      await t.pump(pendingPoll);
      await _settle(t);
      await _settle(t);
      expect(find.text('Getting your sources…'), findsNothing);
      expect(find.textContaining(RegExp('No (music )?sources? yet')), findsOneWidget);
      expect(find.textContaining('Installed'), findsOneWidget);
    });

    testWidgets('$name: when pending empties, the pending rows go and the real list shows', (t) async {
      _phone(t);
      final b = RealLikeBackendC()..pending = ['archive-org'];
      await t.pumpWidget(host(page, b));
      await _settle(t);
      expect(find.byKey(const ValueKey('pending:archive-org')), findsOneWidget);
      expect(find.byKey(const ValueKey('source:archive-org')), findsNothing);
      b.pending = const [];
      await t.pump(pendingPoll);
      await _settle(t);
      await _settle(t);
      expect(find.text('Getting your sources…'), findsNothing);
      expect(find.byKey(const ValueKey('pending:archive-org')), findsNothing);
      expect(find.text('Internet Archive (example)'), findsOneWidget);
      // Polling has stopped: nothing more is asked.
      final reads = b.pendingReads;
      await t.pump(pendingPoll * 3);
      expect(b.pendingReads, reads);
    });
  }

  testWidgets('the poll timer stops when the page is disposed', (t) async {
    _phone(t);
    final b = RealLikeBackendC()..pending = ['archive-org'];
    await t.pumpWidget(host(const SourcesPage(), b));
    await _settle(t);
    await t.pump(pendingPoll);
    await _settle(t);
    expect(b.pendingReads, greaterThan(1));
    await t.pumpWidget(const SizedBox());
    await _settle(t);
    final reads = b.pendingReads;
    await t.pump(pendingPoll * 4);
    expect(b.pendingReads, reads);
  });
}
