import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/extras/credits/credits_sheet.dart';
import 'package:serene_music/ui/mobile/extras/edit/edit_sheet.dart';

import '../browse/fakes.dart' show settle;
import '../browse/mock_data.dart';

class _CreditsData extends MockBrowseData {
  _CreditsData(this.list);
  final List<Credit> list;
  @override
  Future<List<Credit>> credits(String id) async => list;
}

Future<void> _pump(WidgetTester tester, MockBrowseData data, void Function(BuildContext, WidgetRef) open) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.7;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: mockOverrides(data: data),
      child: MaterialApp(
        theme: sereneTheme(),
        home: Scaffold(
          body: Consumer(
            builder: (context, ref, _) => TextButton(onPressed: () => open(context, ref), child: const Text('open')),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await settle(tester);
  await settle(tester);
}

void main() {
  testWidgets('Edit sheet saves a changed title and only that field', (tester) async {
    final data = MockBrowseData();
    await _pump(tester, data, (c, r) => showEditTrack(c, r, MockContent.driftLine));
    expect(find.text('Edit song info'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Drift Line'), 'Drift Line (Demo)');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(data.calls.where((c) => c.startsWith('edit:')), ['edit:track:t-drift-line:title:Drift Line (Demo)']);
    expect(find.textContaining('Saved'), findsOneWidget);
  });

  testWidgets('Edit sheet: putting a field back to the original clears its override', (tester) async {
    final data = MockBrowseData()..edits['track:t-drift-line'] = {'title': 'Other'};
    await _pump(tester, data, (c, r) => showEditTrack(c, r, MockContent.driftLine));
    expect(find.text('Reset to original'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Other'), 'Drift Line');
    await tester.tap(find.text('Save'));
    await settle(tester);
    expect(data.calls.where((c) => c.contains('edit:')), ['unedit:track:t-drift-line:title']);
  });

  testWidgets('Credits sheet groups people by role', (tester) async {
    final data = _CreditsData(const [
      Credit(name: 'Mara Ellis', personId: 'name:Mara Ellis', role: 'performer'),
      Credit(name: 'Sam Rook', personId: 'name:Sam Rook', role: 'composer'),
      Credit(name: 'Mara Ellis', personId: 'name:Mara Ellis', role: 'lyricist'),
      Credit(name: 'Ines Cole', personId: 'name:Ines Cole', role: 'producer'),
      Credit(name: 'Tom Hale', personId: 'name:Tom Hale', role: 'mixing engineer'),
    ]);
    await _pump(tester, data, (c, r) => showCreditsSheet(c, MockContent.driftLine));
    expect(find.text('Credits'), findsOneWidget);
    expect(find.text('Drift Line · Mara Ellis'), findsOneWidget);
    for (final h in ['Performed by', 'Written by', 'Produced by', 'Mixing Engineer']) {
      expect(find.text(h), findsOneWidget);
    }
    expect(find.text('Sam Rook'), findsOneWidget);
    expect(find.text('Mara Ellis'), findsNWidgets(2));
  });

  testWidgets('Credits sheet shows the empty state', (tester) async {
    await _pump(tester, MockBrowseData(), (c, r) => showCreditsSheet(c, MockContent.driftLine));
    expect(find.text('No credits found for this song'), findsOneWidget);
    expect(find.text("Your sources didn't have any credits for it."), findsOneWidget);
  });
}
