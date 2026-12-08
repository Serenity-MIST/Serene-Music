import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/extras/extras_data.dart';
import 'package:serene_music/ui/mobile/extras/import/import.dart';
import 'package:serene_music/ui/mobile/extras/import/imported_providers.dart';

import 'extras_test.dart' show FakeExtras;

const _url = 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M';

const _info = ImportedPlaylistInfo(playlistId: 'p9', name: 'Night drive', songCount: 12, importedAtMs: 0, lastUpdatedMs: 0);

Future<void> _open(WidgetTester tester, {ImportedPlaylistInfo? info, int added = 0, List<String>? updated}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.7;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extrasDataProvider.overrideWithValue(FakeExtras()),
        importedForLinkProvider.overrideWith((ref, url) async => info),
        updateImportedProvider.overrideWithValue((id) async {
          updated?.add(id);
          return UpdateResult(added: added, skippedExisting: 4);
        }),
      ],
      child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: const ImportPlaylistPage(initialUrl: _url))),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  test('update messages', () {
    expect(updateMessage(0), 'Already up to date');
    expect(updateMessage(1), 'Added 1 new song');
    expect(updateMessage(7), 'Added 7 new songs');
  });

  testWidgets('a link not imported before offers Import', (tester) async {
    await _open(tester);
    expect(find.text('Import'), findsOneWidget);
    expect(find.text('Update'), findsNothing);
    expect(find.byKey(const ValueKey('imported-label')), findsNothing);
  });

  testWidgets('an imported link shows the tick and Update instead of Import', (tester) async {
    await _open(tester, info: _info);
    expect(find.text('Imported · 12 songs'), findsOneWidget);
    expect(find.text('Update'), findsOneWidget);
    expect(find.text('Import'), findsNothing);
  });

  testWidgets('Update says how many new songs were added', (tester) async {
    final updated = <String>[];
    await _open(tester, info: _info, added: 3, updated: updated);
    await tester.tap(find.text('Update'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(updated, ['p9']);
    expect(find.text('Added 3 new songs'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Update with nothing new says so', (tester) async {
    await _open(tester, info: _info, added: 0);
    await tester.tap(find.text('Update'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Already up to date'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
  });
}
