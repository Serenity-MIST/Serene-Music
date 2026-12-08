import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/playing/mini_player.dart';
import 'package:serene_music/ui/mobile/playing/now_playing.dart';

import 'fixtures.dart';

const _waiting = 'Waiting for connection…';

void main() {
  setUpAll(loadInter);

  Future<void> settle(WidgetTester t) async {
    await t.pump();
    await t.pump(const Duration(milliseconds: 1600));
    for (var i = 0; i < 4; i++) {
      await t.pump(const Duration(milliseconds: 300));
    }
  }

  bool playBuffering(WidgetTester t) => t.widget<SerenePlayPauseButton>(find.byType(SerenePlayPauseButton)).buffering;

  group('waiting for the network', () {
    testWidgets('Now Playing: flag wins over the raw error, then goes back', (t) async {
      useMockupView(t);
      final f = FakeBackend();
      await t.pumpWidget(app(const NowPlayingPage(), f, nowPlayingSnap(error: 'tcp: ffurl_read returned 0xffffff92'), scaffold: false));
      await settle(t);
      expect(find.text(_waiting), findsNothing);
      expect(find.text('Connection dropped, retrying…'), findsOneWidget);
      expect(playBuffering(t), isFalse);

      f.waiting.value = true;
      await t.pump();
      expect(find.text(_waiting), findsOneWidget);
      expect(find.text('Connection dropped, retrying…'), findsNothing);
      expect(find.textContaining('ffurl'), findsNothing);
      expect(find.textContaining('tcp'), findsNothing);
      expect(playBuffering(t), isTrue);

      f.waiting.value = false;
      await t.pump();
      expect(find.text(_waiting), findsNothing);
      expect(find.text('Connection dropped, retrying…'), findsOneWidget);
      expect(playBuffering(t), isFalse);
    });

    testWidgets('Now Playing: raw core message "Waiting for connection" never shows', (t) async {
      useMockupView(t);
      final f = FakeBackend();
      await t.pumpWidget(app(const NowPlayingPage(), f, nowPlayingSnap(error: 'Waiting for connection'), scaffold: false));
      await settle(t);
      expect(find.text('Waiting for connection'), findsNothing);
      f.waiting.value = true;
      await t.pump();
      expect(find.text('Waiting for connection'), findsNothing);
      expect(find.text(_waiting), findsOneWidget);
    });

    testWidgets('mini player: subtitle and buffering follow the flag', (t) async {
      useMockupView(t);
      final f = FakeBackend();
      await t.pumpWidget(app(const PlayingMiniPlayer(), f, nowPlayingSnap()));
      await t.pump();
      await t.pump(const Duration(milliseconds: 300));
      MiniPlayer mini() => t.widget<MiniPlayer>(find.byType(MiniPlayer));
      expect(mini().artist, driftLine.artistDisplay);
      expect(mini().buffering, isFalse);

      f.waiting.value = true;
      await t.pump();
      expect(find.text(_waiting), findsOneWidget);
      expect(mini().artist, _waiting);
      expect(mini().buffering, isTrue);

      f.waiting.value = false;
      await t.pump();
      expect(find.text(_waiting), findsNothing);
      expect(mini().artist, driftLine.artistDisplay);
      expect(mini().buffering, isFalse);
    });
  });
}
