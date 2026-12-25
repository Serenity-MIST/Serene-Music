// Settings > Downloads (board 02, phone 2) from design-system widgets only.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class DownloadsMock extends StatelessWidget {
  const DownloadsMock({super.key});
  @override
  Widget build(BuildContext context) {
    Widget gap(double px) => SizedBox(height: dp(px));
    Widget amberFoot(String a, String b) => Text.rich(TextSpan(style: SereneType.meta, children: [TextSpan(text: a, style: const TextStyle(color: SereneColors.amber)), TextSpan(text: b)]));
    return SereneScaffold(
      body: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PageHeader(title: 'Downloads', onBack: () {}, padding: EdgeInsets.zero),
          Padding(padding: EdgeInsets.only(top: dp(14), left: dp(4)), child: Text('What this phone keeps, and when. Rules stay on this phone.', style: SereneType.meta)),
          ChoiceRow(title: 'Download over', compact: true, titleTop: dp(24), segHeight: dp(78), options: const ['Wi-Fi only', 'Wi-Fi and mobile data'], selected: 1, onChanged: (_) {}),
          gap(20),
          SliderRow(compact: true, title: 'Monthly mobile data cap', valueLabel: '2 GB', value: 0.4, used: 0.12, onChanged: (_) {}, footStart: amberFoot('0.6 GB', ' downloaded this month'), footEnd: Text('then waits for Wi-Fi', style: SereneType.meta)),
          gap(20),
          SettingsGroup(children: [ToggleRow(compact: true, icon: SereneIcons.sparkles, title: 'Smart downloads', subtitle: 'Keeps what you play lately on this phone', value: true, onChanged: (_) {})]),
          const GroupLabel('What counts', compact: true, top: 22 / 2.7),
          SettingsGroup(children: [
            ToggleRow(compact: true, title: 'Recent playlists and albums', value: true, onChanged: (_) {}),
            ToggleRow(compact: true, title: 'Liked songs', value: true, onChanged: (_) {}),
            ToggleRow(compact: true, title: 'Daily mixes', value: false, onChanged: (_) {}),
          ]),
          ChoiceRow(title: 'Recent means the last', compact: true, titleTop: dp(22), segHeight: dp(78), options: const ['7 days', '14 days', '30 days'], selected: 1, onChanged: (_) {}),
          gap(20),
          SliderRow(compact: true, title: 'Storage limit', valueLabel: '8 GB', value: 0.5, used: 0.26, onChanged: (_) {}, footStart: amberFoot('4.2 GB', ' of 8 GB used'), footEnd: Text('oldest smart ones go first', style: SereneType.meta)),
          gap(20),
          SettingsGroup(children: [
            ToggleRow(compact: true, icon: SereneIcons.bolt, title: 'Only while charging', value: false, onChanged: (_) {}),
            NavRow(grouped: true, compact: true, icon: SereneIcons.download, title: 'Downloaded songs · 212', subtitle: 'Never removed by the rules above', onTap: () {}),
          ]),
        ]),
      ),
    );
  }
}

void main() {
  compareTest('design-downloads', () => const DownloadsMock(), mockup: '02-2-downloads');
}
