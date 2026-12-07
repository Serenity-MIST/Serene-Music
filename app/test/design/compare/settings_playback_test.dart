// Settings > Playback (board 02, phone 1) rebuilt from design-system widgets only.
// Writes build/screens/compare/design-playback.png.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class PlaybackMock extends StatelessWidget {
  const PlaybackMock({super.key});
  @override
  Widget build(BuildContext context) {
    const q = ['Low', 'Normal', 'High', 'Very high'];
    Widget gap(double px) => SizedBox(height: dp(px));
    return SereneScaffold(
      body: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageHeader(title: 'Playback', onBack: () {}, padding: EdgeInsets.zero),
          const GroupLabel('Quality', bold: true, compact: true, top: 30 / 2.7),
          ChoiceRow(title: 'Wi-Fi', icon: SereneIcons.wifi, compact: true, options: q, selected: 3, onChanged: (_) {}),
          gap(16),
          ChoiceRow(title: 'Mobile data', icon: SereneIcons.signalBars, compact: true, options: q, selected: 2, onChanged: (_) {}),
          gap(16),
          ChoiceRow(title: 'Download quality', icon: SereneIcons.download, compact: true, options: q, selected: 3, onChanged: (_) {}),
          gap(16),
          SettingsGroup(children: [ToggleRow(compact: true, title: 'Data saver', subtitle: 'Use less mobile data', value: false, onChanged: (_) {})]),
          const GroupLabel('Volume', bold: true, compact: true),
          SettingsGroup(children: [
            ToggleRow(compact: true, title: 'Normalise volume', subtitle: 'Loud and quiet songs play at one level', value: true, onChanged: (_) {}),
            ToggleRow(compact: true, title: 'Mono audio', value: false, onChanged: (_) {}),
          ]),
          gap(14),
          SliderRow(title: 'Left / right balance', valueLabel: 'Centre', valueMuted: true, inlineLabels: true, centerMark: true, startLabel: 'L', endLabel: 'R', value: 0.5, onChanged: (_) {}),
          const GroupLabel('When the queue ends', bold: true, compact: true),
          SettingsGroup(children: [
            ToggleRow(compact: true, icon: SereneIcons.radioWaves, title: 'Keep playing similar songs', subtitle: 'Smart radio picks up where you left off', value: true, onChanged: (_) {}),
          ]),
          gap(20),
          SettingsGroup(children: [
            NavRow(grouped: true, compact: true, icon: SereneIcons.moon, title: 'Sleep timer and alarm', onTap: () {}),
            NavRow(grouped: true, compact: true, icon: SereneIcons.steeringWheel, title: 'Car mode', onTap: () {}),
          ]),
        ]),
      ),
    );
  }
}

void main() {
  compareTest('design-playback', () => const PlaybackMock(), mockup: '02-1-playback');
}
