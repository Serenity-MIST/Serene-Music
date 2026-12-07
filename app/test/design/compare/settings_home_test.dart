// Settings home (board 01): search and four category pills, from design-system widgets only.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class SettingsHomeMock extends StatelessWidget {
  const SettingsHomeMock({super.key});
  @override
  Widget build(BuildContext context) => SereneScaffold(
        body: Padding(
          padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageHeader(title: 'Settings', onBack: () {}, padding: EdgeInsets.zero),
            SizedBox(height: dp(36)),
            const SearchField(hint: 'Search settings', settings: true),
            SizedBox(height: dp(22)),
            NavRow(icon: SereneIcons.playOutline, title: 'Playback', subtitle: 'Wi-Fi Very high \u00b7 Mobile High \u00b7 similar songs on', onTap: () {}),
            SizedBox(height: dp(22)),
            NavRow(icon: SereneIcons.download, title: 'Downloads', subtitle: 'Wi-Fi and mobile \u00b7 smart on \u00b7 1.9 GB', onTap: () {}),
            SizedBox(height: dp(22)),
            NavRow(icon: SereneIcons.crosshair, title: 'Music sources', subtitleWidget: const HealthLine(parts: [(SourceHealth.ok, '3 working'), (SourceHealth.slow, '1 slow'), (SourceHealth.down, '1 down')]), onTap: () {}),
            SizedBox(height: dp(22)),
            NavRow(icon: SereneIcons.sync, title: 'Your data', subtitleWidget: const HealthLine(parts: [(SourceHealth.ok, 'Live \u00b7 synced now \u00b7 6 hidden')]), onTap: () {}),
          ]),
        ),
      );
}

void main() {
  compareTest('design-settings-home', () => const SettingsHomeMock(), mockup: '01-settings');
}
