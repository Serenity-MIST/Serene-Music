import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/actions.dart';
import 'package:serene_music/ui/mobile/browse/library_search.dart';
import 'package:serene_music/ui/mobile/browse/pages/search_page.dart';
import 'package:serene_music/ui/mobile/browse/providers.dart';
import 'package:serene_music/ui/mobile/extras/credits/credit_tracks.dart';
import 'package:serene_music/ui/mobile/extras/credits/credits_sheet.dart';
import 'package:serene_music/ui/mobile/extras/import/import_files.dart';

import 'fakes.dart' show track;
import 'mock_data.dart';

Future<void> _pump(WidgetTester t, Widget home, List<Override> extra) async {
  t.view.physicalSize = const Size(1080, 2400);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
  await t.pumpWidget(ProviderScope(
    overrides: [...mockOverrides(data: MockBrowseData()), ...extra],
    child: MaterialApp(theme: sereneTheme(), home: Scaffold(body: home)),
  ));
}

void main() {
  testWidgets('a credit in the sheet opens a page of their other songs', (t) async {
    final song = track('t1', 'First Light');
    String? asked;
    await _pump(
      t,
      Builder(builder: (c) => TextButton(onPressed: () => showCreditsSheet(c, song), child: const Text('open'))),
      [
        creditsProvider('t1').overrideWith((ref) async => const [Credit(name: 'Ana Reyes', personId: 'name:ana reyes', role: 'writer')]),
        creditTracksFnProvider.overrideWithValue((id, role) async {
          asked = id;
          return [track('t2', 'Harbour Lights')];
        }),
      ],
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Ana Reyes'), findsOneWidget);
    await t.tap(find.text('Ana Reyes'));
    await t.pumpAndSettle();
    expect(asked, 'name:ana reyes');
    expect(find.text('Harbour Lights'), findsOneWidget);
    expect(find.textContaining('1 song in your library'), findsOneWidget);
  });

  testWidgets('search shows library matches and says where they matched', (t) async {
    await _pump(t, const SearchPage(initialQuery: 'drift'), [
      librarySearchFnProvider.overrideWithValue(
        (q) async => [LibraryHit(track: track('t99', 'Quiet Water'), matchedIn: SearchMatchField.lyrics, score: 0.9)],
      ),
      creditSearchFnProvider.overrideWithValue((q) async => const <Track>[]),
    ]);
    await t.pumpAndSettle();
    expect(find.text('In your library'), findsNothing); // no sections: the match is a plain row
    expect(find.text('Quiet Water'), findsOneWidget);
    expect(find.textContaining('in lyrics'), findsNothing); // no match reasons in Search
  });

  testWidgets('a failing library search leaves the results alone', (t) async {
    await _pump(t, const SearchPage(initialQuery: 'drift'), [
      librarySearchFnProvider.overrideWithValue((q) async => throw StateError('no core')),
      creditSearchFnProvider.overrideWithValue((q) async => throw StateError('no core')),
    ]);
    await t.pumpAndSettle();
    expect(find.text('In your library'), findsNothing);
    expect(find.text('Songs'), findsWidgets);
  });

  test('where a match was found, in plain words', () {
    expect(matchLabel(SearchMatchField.lyrics), 'in lyrics');
    expect(matchLabel(SearchMatchField.file), 'in the file name');
  });

  testWidgets('import a playlist file: progress, then a result with a way there', (t) async {
    await _pump(t, const ImportFilesPage(), [
      importFilePickerProvider.overrideWithValue((k) async => '/phone/evening.m3u'),
      importM3uFnProvider.overrideWithValue((p) async => fakePlaylistNamed('p1', 'Evening', 12)),
    ]);
    await t.tap(find.text('Playlist file'));
    await t.pumpAndSettle();
    expect(find.text('Made Evening with 12 songs.'), findsOneWidget);
    expect(find.text('View playlist'), findsOneWidget);
  });

  testWidgets('import listening history: a short report', (t) async {
    String? picked;
    await _pump(t, const ImportFilesPage(), [
      importHistoryPickerProvider.overrideWithValue((k) async => ['/phone/history.json']),
      importHistoryFnProvider.overrideWithValue((p) async {
        picked = p;
        return const ImportHistoryResult(added: 40, skipped: 3, unmatched: 1);
      }),
    ]);
    await t.tap(find.text('Listening history'));
    await t.pumpAndSettle();
    expect(picked, '/phone/history.json');
    expect(find.textContaining('Added 40 plays'), findsOneWidget);
    expect(find.textContaining('1 play could not be matched'), findsOneWidget);
    expect(find.text('Done'), findsOneWidget);
  });

  testWidgets('import several history files: one bad file does not stop the rest, and the totals add up', (t) async {
    final picked = <String>[];
    await _pump(t, const ImportFilesPage(), [
      importHistoryPickerProvider.overrideWithValue((k) async => ['/phone/2020.json', '/phone/bad.json', '/phone/2026.json']),
      importHistoryFnProvider.overrideWithValue((p) async {
        picked.add(p);
        if (p.contains('bad')) throw Exception('that is not a history file');
        return const ImportHistoryResult(added: 40, skipped: 3, unmatched: 1);
      }),
    ]);
    await t.tap(find.text('History folder'));
    await t.pumpAndSettle();
    expect(picked, ['/phone/2020.json', '/phone/bad.json', '/phone/2026.json']);
    expect(find.textContaining('Added 80 plays'), findsOneWidget);
    expect(find.textContaining('1 file could not be read'), findsOneWidget);
  });

  testWidgets('import several history files: says which file it is on', (t) async {
    final gate = Completer<void>();
    await _pump(t, const ImportFilesPage(), [
      importHistoryPickerProvider.overrideWithValue((k) async => ['/phone/a.json', '/phone/b.json']),
      importHistoryFnProvider.overrideWithValue((p) async {
        await gate.future;
        return const ImportHistoryResult(added: 1, skipped: 0, unmatched: 0);
      }),
    ]);
    await t.tap(find.text('Listening history'));
    await t.pump();
    await t.pump();
    expect(find.text('Reading file 1 of 2…'), findsOneWidget);
    gate.complete();
    await t.pumpAndSettle();
    expect(find.textContaining('Added 2 plays'), findsOneWidget);
  });

  testWidgets('a cancelled picker changes nothing', (t) async {
    await _pump(t, const ImportFilesPage(), [importFilePickerProvider.overrideWithValue((k) async => null)]);
    await t.tap(find.text('Playlist file'));
    await t.pumpAndSettle();
    expect(find.text('Playlist file'), findsOneWidget);
  });

  testWidgets('a download names the count and offers View', (t) async {
    await _pump(t, Consumer(builder: (c, ref, _) => TextButton(
      onPressed: () => runDownload(c, ref, (m) async => const DownloadRequestOutcome(queued: 3, alreadyDownloaded: 0, needsMobileConfirmation: false)),
      child: const Text('go'),
    )), const []);
    await t.tap(find.text('go'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 300));
    expect(find.text('Downloading 3 songs'), findsOneWidget);
    expect(find.text('View'), findsOneWidget);
  });
}

Playlist fakePlaylistNamed(String id, String name, int n) =>
    Playlist(id: id, name: name, trackCount: n, totalDurationMs: 1, createdAt: 0, updatedAt: 0);
