import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/browse/pages/artist/artist_parts.dart' show TopRoundButton;
import 'package:serene_music/ui/mobile/browse/pages/artist_page.dart';
import 'package:serene_music/ui/mobile/browse/pages/library_page.dart';
import 'package:serene_music/ui/mobile/extras/extras_data.dart';
import 'package:serene_music/design/design.dart';

import '../browse/fakes.dart';
import 'extras_test.dart' show FakeExtras;

Finder _tip(String tip) =>
    find.byWidgetPredicate((w) => w is IconCircleButton && w.tooltip == tip);

void main() {
  testWidgets('Library plus sheet offers New playlist and Import a playlist', (tester) async {
    await pumpBrowse(
      tester,
      const LibraryPage(),
      data: FakeData(),
      extra: [extrasDataProvider.overrideWithValue(FakeExtras())],
    );
    await tester.tap(_tip('Add'));
    await settle(tester);
    expect(find.text('New playlist'), findsWidgets);
    expect(find.text('Import a playlist'), findsOneWidget);
    await tester.tap(find.text('Import a playlist'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Paste the link of a playlist from Spotify or YouTube. Serene finds each song and tells you about any it can\'t.'), findsOneWidget);
  });

  testWidgets("Artist page: Don't play this artist asks first, then offers Play this artist again", (tester) async {
    final fake = FakeExtras();
    await pumpBrowse(
      tester,
      const ArtistPageView('ar1'),
      data: FakeData(),
      extra: [extrasDataProvider.overrideWithValue(fake)],
    );
    await tester.tap(find.byWidgetPredicate((w) => w is TopRoundButton && w.tooltip == 'More'));
    await settle(tester);
    await tester.tap(find.text("Don't play this artist"));
    await settle(tester);
    expect(find.text('Block Mara Ellis?'), findsOneWidget);
    await tester.tap(find.text('Block').last);
    await settle(tester);
    expect(fake.calls, ['hide:artist:ar1']);
    await tester.tap(find.byWidgetPredicate((w) => w is TopRoundButton && w.tooltip == 'More'));
    await settle(tester);
    expect(find.text('Play this artist again'), findsOneWidget);

    await tester.tap(find.text('Play this artist again'));
    await settle(tester);
    expect(fake.calls.last, 'unhide:artist:ar1');
    await tester.tap(find.byWidgetPredicate((w) => w is TopRoundButton && w.tooltip == 'More'));
    await settle(tester);
    expect(find.text("Don't play this artist"), findsOneWidget);
  });

  testWidgets('Artist page opens the share sheet', (tester) async {
    await pumpBrowse(
      tester,
      const ArtistPageView('ar1'),
      data: FakeData(),
      extra: [extrasDataProvider.overrideWithValue(FakeExtras())],
    );
    await tester.tap(find.byWidgetPredicate((w) => w is TopRoundButton && w.tooltip == 'More'));
    await settle(tester);
    await tester.tap(find.text('Share'));
    await settle(tester);
    await settle(tester);
    expect(find.text('Share as image card'), findsOneWidget);
  });
}
