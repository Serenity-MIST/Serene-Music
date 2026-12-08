import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show StreamCandidate;
import 'package:serene_music/ui/mobile/playing/source_sheet.dart';

import 'fixtures.dart';

StreamCandidate _c(String plugin, String label, int? ms, {bool playing = false}) => StreamCandidate(
      trackId: driftLine.id,
      pluginId: plugin,
      sourceRef: 'r-$plugin',
      title: 'Drift Line',
      artistDisplay: 'Mara Ellis',
      durationMs: ms,
      score: 0.8,
      label: label,
      picked: false,
      playing: playing,
    );

void main() {
  setUpAll(loadInter);

  testWidgets('every row shows its own kind and length, never a made-up "Official audio"', (t) async {
    useMockupView(t);
    final f = FakeBackend()
      ..cands = [
        _c('a', 'Serene DLP · Music video · 4:12', 252000, playing: true),
        _c('b', 'Serene DLP · Live · 9:30', 570000),
        _c('c', 'Serene DLP · Official audio · 4:05', 245000),
        _c('d', 'Serene DLP · Lyric video · 4:13', null),
        _c('e', 'Serene DLP', 240000),
        _c('f', '', 241000),
      ];
    await t.pumpWidget(app(const SourceSheet(), f, nowPlayingSnap()));
    await t.pump();
    await t.pump();

    expect(find.text('Serene DLP · Music video'), findsOneWidget);
    expect(find.text('Serene DLP · Live'), findsOneWidget);
    expect(find.text('Serene DLP · Official audio'), findsOneWidget);
    expect(find.text('Serene DLP · Lyric video'), findsOneWidget);
    // Exactly one row says "Official audio": the one whose data says so.
    expect(find.textContaining('Official audio'), findsOneWidget);
    // Lengths come from the data (duration field, else the label's tail), once each.
    expect(find.text('4:12'), findsOneWidget);
    expect(find.text('9:30'), findsOneWidget);
    expect(find.text('4:05'), findsOneWidget);
    expect(find.text('4:13'), findsOneWidget);
    // A label with no kind shows as it is, with no kind invented.
    expect(find.text('Serene DLP'), findsOneWidget);
  });
}
