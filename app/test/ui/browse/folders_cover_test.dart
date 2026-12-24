import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/collection_page.dart' show PlaylistPageView;
import 'package:serene_music/ui/mobile/browse/pages/edit_playlist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_lists.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';

import 'mock_data.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist/artist_parts.dart' show TopRoundButton;

const _id = 'pl-low-tide-mornings';

Future<void> _pump(WidgetTester t, MockBrowseData data, Widget page) async {
  t.view.physicalSize = const Size(1080, 1920);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    ProviderScope(
      overrides: mockOverrides(data: data),
      child: MaterialApp(
        theme: sereneTheme(),
        home: Builder(
          builder: (c) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => page)),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  await _settle(t);
}

Future<void> _settle(WidgetTester t) async {
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

// A round button by its tooltip: the page top bars use TopRoundButton, other screens IconCircleButton.
Finder _byTip(String tip) => find.byWidgetPredicate((w) => (w is IconCircleButton && w.tooltip == tip) || (w is TopRoundButton && w.tooltip == tip));

void main() {
  testWidgets('picking a painted cover saves it and closes the sheet', (t) async {
    final data = MockBrowseData();
    await _pump(t, data, const EditPlaylistPage(_id));
    await t.tap(find.text('Change cover'));
    await _settle(t);
    expect(find.text('Painted covers'), findsOneWidget);
    expect(find.text('Choose a photo'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('cover-painted-ember')));
    await _settle(t);
    expect(data.calls, contains('cover:$_id:cover://ember'));
    expect(find.text('Painted covers'), findsNothing);
  });

  testWidgets('the made-up cover option resets the cover', (t) async {
    final data = MockBrowseData();
    await _pump(t, data, const EditPlaylistPage(_id));
    await t.tap(find.text('Change cover'));
    await _settle(t);
    await t.tap(find.byKey(const ValueKey('cover-reset')));
    await _settle(t);
    expect(data.calls, contains('cover:$_id:null'));
  });

  testWidgets('the + sheet makes a new folder', (t) async {
    final data = MockBrowseData();
    await _pump(t, data, const LibraryPage());
    await t.tap(_byTip('Add'));
    await _settle(t);
    await t.tap(find.text('New folder'));
    await _settle(t);
    await t.enterText(find.byType(TextField), 'Gym');
    await t.tap(find.text('Create'));
    await _settle(t);
    expect(data.calls, contains('newFolder:Gym'));
  });

  testWidgets('a folder can be renamed', (t) async {
    final data = MockBrowseData();
    await _pump(t, data, const FolderPage(MockContent.work));
    await t.tap(_byTip('More'));
    await _settle(t);
    await t.tap(find.text('Rename folder'));
    await _settle(t);
    await t.enterText(find.byType(TextField), 'Office');
    await t.tap(find.text('Rename'));
    await _settle(t);
    expect(data.calls, contains('renameFolder:fo-work:Office'));
  });

  testWidgets('deleting a folder asks first, then goes back', (t) async {
    final data = MockBrowseData();
    await _pump(t, data, const FolderPage(MockContent.work));
    await t.tap(_byTip('More'));
    await _settle(t);
    await t.tap(find.text('Delete folder'));
    await _settle(t);
    expect(find.text("Delete 'Work'?"), findsOneWidget);
    expect(find.text('Its playlists move back to your library.'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await _settle(t);
    expect(data.calls.where((c) => c.startsWith('deleteFolder')), isEmpty);

    await t.tap(_byTip('More'));
    await _settle(t);
    await t.tap(find.text('Delete folder'));
    await _settle(t);
    await t.tap(find.text('Delete').last);
    await _settle(t);
    expect(data.calls, contains('deleteFolder:fo-work'));
    expect(find.byType(FolderPage), findsNothing);
  });

  testWidgets('deleting a playlist asks first, then goes back', (t) async {
    final data = MockBrowseData();
    await _pump(t, data, const PlaylistPageView('pl-low-tide-mornings'));
    Future<void> ask() async {
      await t.tap(_byTip('More'));
      await _settle(t);
      await t.tap(find.text('Delete playlist'));
      await _settle(t);
    }

    await ask();
    expect(find.textContaining('It goes from your other devices too.'), findsOneWidget);
    await t.tap(find.text('Cancel'));
    await _settle(t);
    expect(data.calls.where((c) => c.startsWith('deletePlaylist')), isEmpty);

    await ask();
    await t.tap(find.text('Delete').last);
    await _settle(t);
    expect(data.calls, contains('deletePlaylist:pl-low-tide-mornings'));
    expect(find.byType(PlaylistPageView), findsNothing);
  });
}
