// Helpers for the Library's one-line chips: the type chips scroll, the filters live in a dialog.
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import 'fakes.dart';

/// Taps a type chip (Playlists, Albums, Artists, Folders), scrolling the chip row first if it is
/// off to the side.
Future<void> tapLibraryChip(WidgetTester t, String label) async {
  final width = t.view.physicalSize.width / t.view.devicePixelRatio;
  for (var i = 0; i < 8; i++) {
    final f = find.text(label);
    if (f.evaluate().isNotEmpty && t.getRect(f.first).right < width - 90) break;
    await t.drag(find.byType(ChipRow).first, const Offset(-120, 0));
    await t.pump(const Duration(milliseconds: 300));
  }
  await t.tap(find.text(label).first);
  await t.pump(const Duration(milliseconds: 500));
  await settle(t);
}

/// Opens the Filter dialog and picks [label] (Downloaded, Local, Liked, or Show everything).
Future<void> pickLibraryFilter(WidgetTester t, String label) async {
  await t.tap(find.text('Filter'));
  await t.pump(const Duration(milliseconds: 500));
  await t.tap(find.text(label));
  await t.pump(const Duration(milliseconds: 500));
  await settle(t);
}
