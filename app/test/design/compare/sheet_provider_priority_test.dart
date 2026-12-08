// Provider priority sheet (board 02, phone 6) from design-system widgets only.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class ProviderPriorityMock extends StatelessWidget {
  const ProviderPriorityMock({super.key});
  @override
  Widget build(BuildContext context) {
    Widget drag(String n, String a, String b, {bool lift = false, double opacity = 1}) => Opacity(
          opacity: opacity,
          child: Container(
            constraints: BoxConstraints(minHeight: dp(120)),
                        padding: EdgeInsets.only(left: dp(18), right: dp(40)),
            decoration: BoxDecoration(
              color: lift ? SereneColors.lifted : SereneColors.surface2,
              borderRadius: SereneRadii.pill,
              border: lift ? Border.all(color: SereneColors.amber, width: dp(3)) : null,
              boxShadow: lift ? [BoxShadow(color: const Color(0x8C000000), offset: Offset(0, dp(24)), blurRadius: dp(50))] : null,
            ),
            transform: lift ? Matrix4.translationValues(0, -dp(6), 0) : null,
            child: Row(children: [
              Container(
                width: dp(84),
                height: dp(84),
                alignment: Alignment.center,
                decoration: BoxDecoration(shape: BoxShape.circle, color: lift ? SereneColors.amber : SereneColors.fill),
                child: Text(n, style: SereneType.rowStrong.copyWith(color: lift ? SereneColors.ground : SereneColors.ink)),
              ),
              SizedBox(width: dp(28)),
              Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [Text(a, style: SereneType.row), Text(b, style: SereneType.meta)])),
              SereneIcon(SereneIcons.dragHandle, size: dp(44), color: lift ? SereneColors.ink : SereneColors.ink2),
            ]),
          ),
        );
    Widget src(String l, SourceHealth h, String n) => SizedBox(
          width: dp(170),
          child: Column(children: [
            PluginBadge(letter: l, health: h, size: dp(104), fontSize: dp(40)),
            SizedBox(height: dp(16)),
            Text(n, style: SereneType.caption.copyWith(height: null), maxLines: 1),
          ]),
        );
    return SereneScaffold(
      body: Stack(children: [
        Padding(
          padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30), SereneSpace.gutter, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            PageHeader(title: 'Music sources', onBack: () {}, padding: EdgeInsets.zero),
            Padding(padding: EdgeInsets.only(top: dp(16), left: dp(4)), child: Text('Every source is a plugin. Serene ships with none.', style: SereneType.meta)),
            const GroupLabel('Installed · 5', top: 30 / 2.7),
            SettingsGroup(flush: true, children: [
              Padding(
                padding: EdgeInsets.fromLTRB(dp(34), dp(30), dp(34), dp(10)),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  src('H', SourceHealth.ok, 'Harbor'),
                  src('T', SourceHealth.ok, 'Tidewell'),
                  src('F', SourceHealth.slow, 'Fernmark'),
                  src('O', SourceHealth.down, 'Oakline'),
                  src('L', SourceHealth.ok, 'Local files'),
                ]),
              ),
              Padding(padding: EdgeInsets.fromLTRB(dp(44), dp(12), dp(44), dp(30)), child: Text(' ', style: SereneType.meta)),
            ]),
          ]),
        ),
        Positioned.fill(child: Container(color: SereneColors.scrim)),
        Align(
          alignment: Alignment.bottomCenter,
          child: SheetScaffold(
            title: 'Provider priority',
            subtitle: 'Drag to choose who wins. Top goes first.',
            smallTitle: true,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              ChoiceRow(title: '', icon: null, options: const ['Covers', 'Names', 'Lyrics'], selected: 0, background: SereneColors.surface2, onChanged: (_) {}),
              SizedBox(height: dp(30)),
              drag('1', 'Deezer', 'Wins for covers'),
              SizedBox(height: dp(14)),
              drag('2', 'iTunes', 'Moving…', lift: true),
              SizedBox(height: dp(14)),
              drag('3', 'MusicBrainz', 'Next if the ones above have none'),
              SizedBox(height: dp(14)),
              drag('4', 'YouTube Music', 'Next if the ones above have none'),
              SizedBox(height: dp(14)),
              drag('5', 'Spotify', 'Optional · no key added', opacity: 0.5),
              SizedBox(height: dp(28)),
              const SettingsNote(icon: SereneIcons.edit, text: 'Your own edits to a song always win over every provider.', padding: EdgeInsets.symmetric(horizontal: 20 / 2.7)),
              SizedBox(height: dp(30)),
              PrimaryButton(label: 'Done', onPressed: () {}, expand: true),
            ]),
          ),
        ),
      ]),
    );
  }
}

void main() {
  compareTest('design-provider-priority', () => const ProviderPriorityMock(), mockup: '02-6-provider-priority');
}
