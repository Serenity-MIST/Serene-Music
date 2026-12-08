import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import 'fakes.dart';

Future<void> settle(WidgetTester t) async {
  await t.pump();
  await t.pump(const Duration(milliseconds: 300));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  void tall(WidgetTester t) {
    t.view.physicalSize = const Size(1080, 3000);
    t.view.devicePixelRatio = 2.5;
    addTearDown(t.view.reset);
  }

  testWidgets('smart radio switch writes keep_playing_similar false then true', (t) async {
    tall(t);
    final b = FakeBackend();
    await t.pumpWidget(host(const PlaybackPage(), b, audio: FakeAudio()));
    await settle(t);
    expect(keepSimilarKey, 'keep_playing_similar');
    await t.tap(find.text('Autoplay and suggestions'));
    await settle(t);
    expect(b.settings['keep_playing_similar'], 'false');
    await t.tap(find.text('Autoplay and suggestions'));
    await settle(t);
    expect(b.settings['keep_playing_similar'], 'true');
  });

  test('sizes are decimal and agree', () {
    expect(formatBytes(4.3e9), '4.3 GB');
    expect(formatBytes(512e6), '512 MB');
    expect(formatMb(4300), '4.3 GB');
    expect(formatMb(512), '512 MB');
    expect(formatMb(8000), '8 GB');
    expect(formatDataGb(600e6), '0.6 GB');
    // The picker writes MB; the label reads the same MB, and formatBytes of the same bytes agrees.
    for (final mb in [1000, 2500, 4300, 8000]) {
      expect(formatMb(mb), formatBytes(mb * 1e6).replaceAll('.0 ', ' '));
    }
  });
}
