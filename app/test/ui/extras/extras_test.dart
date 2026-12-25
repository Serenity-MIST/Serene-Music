import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/extras/block/block.dart';
import 'package:serene_music/ui/mobile/extras/extras_data.dart';
import 'package:serene_music/ui/mobile/extras/import/import.dart';
import 'package:serene_music/ui/mobile/extras/import/import_files.dart';
import 'package:serene_music/ui/mobile/extras/import/import_zip_page.dart';
import 'package:serene_music/ui/mobile/extras/share/share.dart';
import 'package:serene_music/ui/mobile/extras/share/share_card.dart';

class FakeExtras implements ExtrasData {
  FakeExtras({this.links = const [], this.hidden = false, this.linksFail = false});
  final List<ShareLink> links;
  final bool linksFail;
  bool hidden;

  final calls = <String>[];
  late StreamController<ImportEvent> importer;
  bool importCancelled = false;
  String? importedUrl;

  @override
  Stream<ImportEvent> importPlaylist(String url) {
    importedUrl = url;
    importer = StreamController<ImportEvent>(onCancel: () => importCancelled = true);
    return importer.stream;
  }

  bool whole = true;
  String? importedFile;

  @override
  Stream<ImportEvent> importPlaylistFile(String path) {
    importedFile = path;
    importer = StreamController<ImportEvent>(onCancel: () => importCancelled = true);
    return importer.stream;
  }

  @override
  Future<List<ZippedPlaylist>> zippedPlaylists(String path) async => const [
    ZippedPlaylist(file: 'Liked_Songs.csv', title: 'Liked Songs (Spotify)', songs: 3, have: false, missing: 3),
    ZippedPlaylist(file: 'Saved_Albums.csv', title: 'Saved Albums (Spotify)', songs: 90, have: false, missing: 90),
    ZippedPlaylist(file: 'Gym.csv', title: 'Gym', songs: 40, have: false, missing: 40),
    ZippedPlaylist(file: 'Drive.csv', title: 'Drive', songs: 9, have: true, missing: 2),
    ZippedPlaylist(file: 'Zion.csv', title: 'Zion', songs: 5, have: true, missing: 0),
  ];

  List<String>? zipFiles;
  @override
  Future<int> importZippedPlaylists(String path, List<String> files) async => (zipFiles = files).length;

  @override
  Future<ImportPreview> previewImport(String url) async => ImportPreview(title: 'Lo-fi', total: 100, complete: whole);

  @override
  Future<List<RunningImport>> runningImports() async => const [];

  @override
  Future<List<ShareLink>> shareLinks(EntityType type, String id) async {
    if (linksFail) throw Exception('boom');
    return links;
  }

  @override
  Future<bool> isHidden(EntityType type, String id) async => hidden;
  @override
  Future<void> hide(EntityType type, String id) async {
    calls.add('hide:${type.name}:$id');
    hidden = true;
  }

  @override
  Future<void> unhide(EntityType type, String id) async {
    calls.add('unhide:${type.name}:$id');
    hidden = false;
  }
}

class FakeShare implements ShareActions {
  final copied = <String>[];
  final sent = <String>[];
  final images = <Uint8List>[];
  @override
  Future<void> copy(String text) async => copied.add(text);
  @override
  Future<void> shareText(String text, {String? subject}) async => sent.add(text);
  @override
  Future<void> shareImage(Uint8List png, {String? text, String? subject}) async =>
      images.add(png);
}

Future<void> pump(
  WidgetTester tester,
  Widget home, {
  required FakeExtras extras,
  FakeShare? share,
  String? picked,
  ZipHolds? holds,
  List<String>? history,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.7;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        extrasDataProvider.overrideWithValue(extras),
        importFilePickerProvider.overrideWithValue((_) async => picked),
        importHistoryPickerProvider.overrideWithValue((_) async => [?picked]),
        zipHoldsFnProvider.overrideWithValue((_) async => holds ?? (throw StateError('not a zip'))),
        if (history != null) ...[
          importHistoryFnProvider.overrideWithValue((p) async {
            history.addAll(p);
            return const HistoryImportStart(filesRead: 1, filesFailed: 0, playsSaved: 42, alreadyThere: 0, tooShort: 0, duplicates: 0, notMusic: 0, songsToLink: 0);
          }),
          importHistoryProgressFnProvider.overrideWithValue(() async => const HistoryImportProgress(running: false, songsWaiting: 0, files: [])),
        ],
        if (share != null) shareActionsProvider.overrideWithValue(share),
      ],
      child: MaterialApp(
        theme: sereneTheme(),
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => home)),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await settle(tester);
}

ImportReport report({String? playlistId = 'pl1', List<String> warnings = const []}) => ImportReport(
  playlistId: playlistId,
  sourceUrl: 'https://open.spotify.com/playlist/x',
  title: 'Today Hits',
  total: 5,
  matched: 3,
  notFound: const [
    ImportMiss(position: 2, title: 'Lost Song', artists: ['Ann', 'Bo'], reason: 'No match found'),
  ],
  uncertain: const [
    ImportMiss(position: 4, title: 'Maybe Song', artists: ['Cy'], reason: 'Matched with low confidence'),
  ],
  warnings: warnings,
  complete: true,
);

const _spotify = 'https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M';

Finder byTip(String tip) =>
    find.byWidgetPredicate((w) => w is IconCircleButton && w.tooltip == tip);

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(seconds: 1));
  await t.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('all playlists at once: pick the zip, untick one, import the rest', (t) async {
    final extras = FakeExtras();
    await pump(t, const ImportFilesPage(), extras: extras, picked: '/phone/spotify_playlists.zip');
    await t.tap(find.text('All playlists at once'));
    await settle(t);
    // Saved albums are not ticked from the start.
    expect(find.text('2 of 5 playlists'), findsOneWidget);
    expect(find.text('Import 43 songs'), findsOneWidget);
    // Playlists that are here already are not either, and say so.
    expect(find.text('In your library, 2 songs to add'), findsOneWidget);
    expect(find.text('In your library'), findsOneWidget);
    await t.tap(find.text('Liked Songs (Spotify)'));
    await settle(t);
    await t.tap(find.text('Import 40 songs'));
    await settle(t);
    expect(extras.zipFiles, ['Gym.csv']);
    expect(find.text('Importing 1 playlist'), findsOneWidget);
  });

  for (final row in ['All playlists at once', 'Listening history']) {
    testWidgets('a history zip is imported as history from "$row"', (t) async {
      final history = <String>[];
      await pump(t, const ImportFilesPage(), extras: FakeExtras(), picked: '/phone/my_spotify_data.zip', history: history, holds: const ZipHolds(playlists: false, history: true));
      await t.tap(find.text(row));
      await settle(t);
      expect(history, ['/phone/my_spotify_data.zip']);
      expect(find.byType(ImportZipPage), findsNothing);
      expect(find.textContaining('42'), findsOneWidget);
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a playlists zip shows its playlists from "$row"', (t) async {
      final history = <String>[];
      await pump(t, const ImportFilesPage(), extras: FakeExtras(), picked: '/phone/lists.zip', history: history, holds: const ZipHolds(playlists: true, history: false));
      await t.tap(find.text(row));
      await settle(t);
      expect(find.byType(ImportZipPage), findsOneWidget);
      expect(history, isEmpty);
    });
  }

  testWidgets('all playlists at once: another kind of file is not taken', (t) async {
    final extras = FakeExtras();
    await pump(t, const ImportFilesPage(), extras: extras, picked: '/phone/a.csv');
    await t.tap(find.text('All playlists at once'));
    await settle(t);
    expect(find.textContaining('Choose the .zip with your playlists', skipOffstage: false), findsOneWidget);
    expect(extras.importedFile, isNull);
  });

  group('isImportLink', () {
    test('accepts links and Spotify URIs only', () {
      expect(isImportLink(_spotify), isTrue);
      expect(isImportLink('  https://youtube.com/playlist?list=PL1 '), isTrue);
      expect(isImportLink('spotify:playlist:37i9dQZF1DXcBWIGoYBM5M'), isTrue);
      expect(isImportLink('hello there'), isFalse);
      expect(isImportLink(''), isFalse);
    });
  });

  group('Import page', () {
    testWidgets('rejects text that is not a link', (tester) async {
      final fake = FakeExtras();
      await pump(tester, const ImportPlaylistPage(), extras: fake);
      
      await tester.enterText(find.byType(TextField), 'nope');
      await tester.tap(find.text('Import'));
      await settle(tester);
      expect(find.text("That doesn't look like a playlist link."), findsOneWidget);
      expect(fake.importedUrl, isNull);
    });

    testWidgets('shows live progress, then the report', (tester) async {
      final fake = FakeExtras();
      await pump(tester, const ImportPlaylistPage(), extras: fake);
      await tester.enterText(find.byKey(const ValueKey('import-link')), _spotify);
      await tester.tap(find.text('Import'));
      await settle(tester);
      expect(fake.importedUrl, _spotify);
      expect(find.text('Reading the playlist...'), findsOneWidget);

      fake.importer.add(const ImportEvent(
        kind: ImportEventKind.progress,
        done: 3,
        total: 5,
        currentTitle: 'Blue Hour',
      ));
      await settle(tester);
      expect(find.text('3 of 5'), findsOneWidget);
      expect(find.text('Blue Hour'), findsOneWidget);

      fake.importer.add(ImportEvent(
        kind: ImportEventKind.done,
        done: 5,
        total: 5,
        report: report(warnings: ['No ISRCs']),
      ));
      await settle(tester);
      expect(find.text('Import report'), findsWidgets);
      expect(find.text('of 5 found'), findsOneWidget);
      expect(find.text('3 matched'), findsOneWidget);
      expect(find.text('1 to check'), findsOneWidget);
      expect(find.text('1 not found'), findsOneWidget);
      expect(find.text('Not found'), findsOneWidget);
      expect(find.text('Lost Song'), findsOneWidget);
      expect(find.text('Ann, Bo'), findsOneWidget);
      expect(find.text('Check this one'), findsOneWidget);
      expect(find.text('Maybe Song'), findsOneWidget);
      expect(find.text('No ISRCs'), findsOneWidget);
      expect(find.text('Open playlist'), findsOneWidget);
    });

    testWidgets('a cut-off playlist says so before the import and takes a file', (tester) async {
      final fake = FakeExtras()..whole = false;
      await pump(tester, const ImportPlaylistPage(initialUrl: _spotify), extras: fake, picked: '/x/lofi.csv');
      await tester.tap(find.text('Import'));
      await settle(tester);
      expect(find.text('Only the first 100 songs can be read from this link'), findsOneWidget);
      expect(fake.importedUrl, isNull);
      await tester.tap(find.text('Choose the file'));
      await settle(tester);
      expect(fake.importedFile, '/x/lofi.csv');
      expect(find.byKey(const ValueKey('import-count')), findsOneWidget);
    });

    testWidgets('the first songs can still be imported from the link', (tester) async {
      final fake = FakeExtras()..whole = false;
      await pump(tester, const ImportPlaylistPage(initialUrl: _spotify), extras: fake);
      await tester.tap(find.text('Import'));
      await settle(tester);
      await tester.tap(find.byKey(const Key('importPart')));
      await settle(tester);
      expect(fake.importedUrl, _spotify);
    });

    testWidgets('a failed import offers Try again', (tester) async {
      final fake = FakeExtras();
      await pump(tester, const ImportPlaylistPage(initialUrl: _spotify), extras: fake);
      await tester.tap(find.text('Import'));
      await settle(tester);
      fake.importer.add(const ImportEvent(
        kind: ImportEventKind.failed,
        done: 0,
        total: 0,
        error: 'That playlist is private.',
      ));
      await settle(tester);
      expect(find.text("Couldn't import this playlist"), findsOneWidget);
      expect(find.text('That playlist is private.'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await settle(tester);
      expect(find.byKey(const ValueKey('import-link')), findsOneWidget);
    });

    testWidgets('an import that ends while the question is open shows its report', (tester) async {
      final fake = FakeExtras();
      await pump(tester, const ImportPlaylistPage(initialUrl: _spotify), extras: fake);
      await tester.tap(find.text('Import'));
      await settle(tester);
      await tester.tap(byTip('Back'));
      await settle(tester);
      expect(find.text('Stop watching?'), findsOneWidget);
      fake.importer.add(const ImportEvent(kind: ImportEventKind.failed, done: 0, total: 0, error: 'That playlist is private.'));
      await settle(tester);
      expect(find.text('Stop watching?'), findsNothing);
      expect(find.text('That playlist is private.'), findsOneWidget);
    });

    testWidgets('back while importing asks first; Leave stops watching', (tester) async {
      final fake = FakeExtras();
      await pump(tester, const ImportPlaylistPage(initialUrl: _spotify), extras: fake);
      await tester.tap(find.text('Import'));
      await settle(tester);

      await tester.tap(byTip('Back'));
      await settle(tester);
      expect(find.text('Stop watching?'), findsOneWidget);

      await tester.tap(find.text('Keep waiting'));
      await settle(tester);
      expect(find.text('Import a playlist'), findsWidgets);
      expect(fake.importCancelled, isFalse);

      await tester.tap(byTip('Back'));
      await settle(tester);
      await tester.tap(find.text('Leave'));
      await settle(tester);
      await settle(tester);
      expect(fake.importCancelled, isTrue);
      expect(find.text('Import a playlist'), findsNothing);
    });
  });

  group('Import report', () {
    testWidgets('Open playlist hands over the playlist id', (tester) async {
      String? opened;
      await pump(
        tester,
        ImportReportPage(report: report(), onOpenPlaylist: (_, id) => opened = id),
        extras: FakeExtras(),
      );
      await tester.tap(find.text('Open playlist'));
      expect(opened, 'pl1');
    });

    testWidgets('no button without a playlist, and a clean report says so', (tester) async {
      final clean = ImportReport(
        sourceUrl: 'u',
        title: 'T',
        total: 2,
        matched: 2,
        notFound: const [],
        uncertain: const [],
        warnings: const [],
        complete: true,
      );
      await pump(tester, ImportReportPage(report: clean), extras: FakeExtras());
      expect(find.text('Open playlist'), findsNothing);
      expect(find.text('Every song was found.'), findsOneWidget);
      expect(find.text('Check this one'), findsNothing);
      expect(find.text('Done'), findsOneWidget);
    });
  });

  group('Share sheet', () {
    const target = ShareTarget(
      type: EntityType.track,
      id: 't1',
      title: 'First Light',
      artist: 'Mara Ellis',
    );
    Widget opener() => Builder(
      builder: (c) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => showShareSheet(c, target: target),
            child: const Text('share'),
          ),
        ),
      ),
    );

    testWidgets('lists links; copy and share use them', (tester) async {
      final share = FakeShare();
      await pump(
        tester,
        opener(),
        extras: FakeExtras(links: const [
          ShareLink(pluginId: 'serene.deezer', label: 'Deezer', url: 'https://www.deezer.com/track/1'),
          ShareLink(pluginId: 'serene.musicbrainz', label: 'MusicBrainz', url: 'https://musicbrainz.org/recording/x'),
        ]),
        share: share,
      );
      await tester.tap(find.text('share'));
      await settle(tester);
      expect(find.text('Deezer'), findsOneWidget);
      expect(find.text('MusicBrainz'), findsOneWidget);
      expect(find.text('First Light by Mara Ellis'), findsOneWidget);

      await tester.tap(byTip('Copy Deezer'));
      await settle(tester);
      expect(share.copied, ['https://www.deezer.com/track/1']);

      await tester.tap(byTip('Share MusicBrainz'));
      await settle(tester);
      expect(share.sent, ['First Light by Mara Ellis\nhttps://musicbrainz.org/recording/x']);
    });

    testWidgets('falls back to Title by Artist when there are no links', (tester) async {
      final share = FakeShare();
      await pump(tester, opener(), extras: FakeExtras(), share: share);
      await tester.tap(find.text('share'));
      await settle(tester);
      expect(find.text('Share as text'), findsOneWidget);
      await tester.tap(byTip('Share Share as text'));
      await settle(tester);
      expect(share.sent, ['First Light by Mara Ellis']);
    });

    testWidgets('falls back when the core cannot be asked', (tester) async {
      await pump(tester, opener(), extras: FakeExtras(linksFail: true), share: FakeShare());
      await tester.tap(find.text('share'));
      await settle(tester);
      expect(find.text('Share as text'), findsOneWidget);
    });

    testWidgets('the image card renders a PNG and is shared', (tester) async {
      final share = FakeShare();
      await pump(tester, opener(), extras: FakeExtras(), share: share);
      await tester.tap(find.text('share'));
      await settle(tester);
      await tester.runAsync(() async {
        await tester.tap(find.text('Share as image card'));
        for (var i = 0; i < 100 && share.images.isEmpty; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      expect(share.images, hasLength(1));
      // PNG signature.
      expect(share.images.first.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
    });

    testWidgets('card draws title and artist', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: sereneTheme(),
          home: const Scaffold(body: SingleChildScrollView(child: ShareCard(target: target))),
        ),
      );
      expect(find.text('First Light'), findsOneWidget);
      expect(find.text('Mara Ellis'), findsOneWidget);
      expect(find.text('Serene'), findsOneWidget);
    });
  });

  group('Block artist', () {
    Widget page(FakeExtras fake, void Function(bool?) done) => Consumer(
      builder: (context, ref, _) => Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextButton(
                onPressed: () async => done(
                  await setArtistBlocked(context, ref, id: 'ar1', name: 'Mara Ellis', block: true),
                ),
                child: const Text('block'),
              ),
              TextButton(
                onPressed: () async => done(
                  await setArtistBlocked(context, ref, id: 'ar1', name: 'Mara Ellis', block: false),
                ),
                child: const Text('unblock'),
              ),
            ],
          ),
        ),
      ),
    );

    testWidgets('asks first, then hides the artist', (tester) async {
      final fake = FakeExtras();
      bool? result = false;
      await pump(tester, page(fake, (r) => result = r), extras: fake);
      await tester.tap(find.text('block'));
      await settle(tester);
      expect(find.text('Block Mara Ellis?'), findsOneWidget);
      expect(fake.calls, isEmpty);
      await tester.tap(find.text('Block'));
      await settle(tester);
      expect(fake.calls, ['hide:artist:ar1']);
      expect(result, isTrue);
    });

    testWidgets('cancel does nothing', (tester) async {
      final fake = FakeExtras();
      bool? result = true;
      await pump(tester, page(fake, (r) => result = r), extras: fake);
      await tester.tap(find.text('block'));
      await settle(tester);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(fake.calls, isEmpty);
      expect(result, isNull);
    });

    testWidgets('unblock needs no confirmation', (tester) async {
      final fake = FakeExtras(hidden: true);
      bool? result;
      await pump(tester, page(fake, (r) => result = r), extras: fake);
      await tester.tap(find.text('unblock'));
      await settle(tester);
      expect(fake.calls, ['unhide:artist:ar1']);
      expect(result, isFalse);
    });
  });
}
