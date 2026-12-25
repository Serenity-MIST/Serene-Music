import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/pages/edit_playlist_page.dart';

import 'mock_data.dart';

const _id = 'pl-low-tide-mornings';

Finder _byTip(String tip) => find.byWidgetPredicate((w) => w is IconCircleButton && w.tooltip == tip);

/// Opens the page from a button, so Save can pop it.
Future<void> _open(WidgetTester t, MockBrowseData data) async {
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
              onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => const EditPlaylistPage(_id))),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await t.tap(find.text('open'));
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

Future<void> _save(WidgetTester t) async {
  await t.tap(find.text('Save'));
  for (var i = 0; i < 8; i++) {
    await t.pump(const Duration(milliseconds: 150));
  }
}

void main() {
  testWidgets('shows the playlist, its folder and its songs', (t) async {
    await _open(t, MockBrowseData());
    expect(find.text('Edit playlist'), findsOneWidget);
    expect(find.text('Mornings'), findsOneWidget);
    expect(find.text('First Light'), findsOneWidget);
    expect(find.text('Harbour Lights'), findsOneWidget);
    expect(find.text('Drag to reorder'), findsOneWidget);
  });

  testWidgets('save with no changes writes nothing and closes', (t) async {
    final data = MockBrowseData();
    await _open(t, data);
    await _save(t);
    expect(data.calls, isEmpty);
    expect(find.text('Edit playlist'), findsNothing);
  });

  testWidgets('save sends the new name and description', (t) async {
    final data = MockBrowseData();
    await _open(t, data);
    await t.enterText(find.byKey(const ValueKey('edit-name')), 'Early tides');
    await t.enterText(find.byKey(const ValueKey('edit-description')), 'Quiet start');
    await _save(t);
    expect(data.calls, ['update:$_id:Early tides:Quiet start']);
    expect(find.text('Edit playlist'), findsNothing);
  });

  testWidgets('remove takes the song off the list and sends it on save', (t) async {
    final data = MockBrowseData();
    await _open(t, data);
    await t.tap(_byTip('Remove Green Hour'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 250)); // the row closes over 200 ms
    await t.pump(const Duration(milliseconds: 50)); // then leaves the list
    expect(find.text('Green Hour'), findsNothing);
    expect(data.calls, isEmpty, reason: 'nothing is written before Save');
    await _save(t);
    expect(data.calls, ['remove:[it-1]']);
  });

  testWidgets('drag to reorder sends one move on save', (t) async {
    final data = MockBrowseData();
    await _open(t, data);
    final g = await t.startGesture(t.getCenter(find.byKey(const ValueKey('drag-it-0'))));
    await t.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 12; i++) {
      await g.moveBy(const Offset(0, 9));
      await t.pump(const Duration(milliseconds: 50));
    }
    await g.up();
    await t.pump(const Duration(milliseconds: 500));
    await t.pumpAndSettle();
    // First Light now sits below Green Hour.
    expect(t.getTopLeft(find.text('First Light')).dy, greaterThan(t.getTopLeft(find.text('Green Hour')).dy));
    await _save(t);
    expect(data.calls, hasLength(1));
    expect(data.calls.single, startsWith('move:it-0:after:it-'));
  });

  testWidgets('move to folder picks a folder and sends it on save', (t) async {
    final data = MockBrowseData();
    await _open(t, data);
    await t.tap(find.byKey(const ValueKey('edit-folder')));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
    await t.tap(find.text('Work'));
    for (var i = 0; i < 6; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('Work'), findsOneWidget);
    await _save(t);
    expect(data.calls, ['folder:$_id:fo-work']);
  });

  testWidgets('Close asks first when something was changed, and not when nothing was', (t) async {
    await _open(t, MockBrowseData());
    Future<void> close() async {
      await t.tap(_byTip('Close'));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 150));
      }
    }

    await t.enterText(find.byType(TextField).first, 'Quiet mornings');
    await t.pump();
    await close();
    expect(find.text('Leave without saving?'), findsOneWidget);
    await t.tap(find.text('Leave'));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
    expect(find.text('Edit playlist'), findsNothing);

    await t.tap(find.text('open'));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 150));
    }
    await close();
    expect(find.text('Leave without saving?'), findsNothing);
    expect(find.text('Edit playlist'), findsNothing);
  });
}
