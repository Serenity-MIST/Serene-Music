// Profile (board 01): the parts made of design-system widgets (avatar ring, settings
// shortcuts, health dots) plus plain layout for the rest.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

class ProfileMock extends StatelessWidget {
  const ProfileMock({super.key});
  @override
  Widget build(BuildContext context) {
    Widget device(Object icon, String name, String state) => Expanded(
          child: Container(
            height: dp(120),
            padding: EdgeInsets.symmetric(horizontal: dp(36)),
            decoration: BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
            child: Row(children: [
              sereneGlyph(icon, size: dp(44), color: SereneColors.ink),
              SizedBox(width: dp(20)),
              Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(name, style: SereneType.rowStrong.copyWith(fontSize: dp(30))),
                Text.rich(TextSpan(style: SereneType.meta.copyWith(fontSize: dp(28)), children: [TextSpan(text: '\u25cf', style: TextStyle(color: SereneColors.ok)), TextSpan(text: ' $state')])),
              ]),
            ]),
          ),
        );
    return SereneScaffold(
      tint: SereneColors.tint,
      miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', cover: SereneCover.lowTide, progress: 0.377),
      nav: SereneNavBar(index: 3, onChanged: (_) {}),
      body: Padding(
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(30 + 10), SereneSpace.gutter, 0),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const AvatarRing(initial: 'S'),
            SizedBox(width: dp(36)),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Your name', style: SereneType.title),
              SizedBox(height: dp(8)),
              Text('Listening since March 2026', style: SereneType.meta),
            ])),
            IconCircleButton(icon: SereneIcons.settings, onPressed: () {}),
          ]),
          SizedBox(height: dp(44)),
          Row(children: [device(SereneIcons.phone, 'This phone', 'Synced now'), SizedBox(width: dp(20)), device(SereneIcons.desktop, 'PC', '2 min ago')]),
          SizedBox(height: dp(28)),
          Container(
            constraints: BoxConstraints(minHeight: dp(300)),
            padding: EdgeInsets.symmetric(horizontal: dp(80), vertical: dp(46)),
            decoration: BoxDecoration(
              borderRadius: const BorderRadius.all(Radius.circular(150 / 2.7)),
              gradient: LinearGradient(begin: const Alignment(-0.55, -0.83), end: const Alignment(0.55, 0.83), colors: [const Color(0xFF123F48), SereneColors.surface], stops: const [0, 0.7]),
            ),
            child: Stack(children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('All time', style: SereneType.meta),
                SizedBox(height: dp(6)),
                Text('18 d 6 h', style: SereneType.hero),
                SizedBox(height: dp(10)),
                Text('Phone 11 d 2 h \u00b7 PC 7 d 4 h', style: SereneType.meta),
              ]),
              Positioned(
                right: dp(-10),
                top: dp(24),
                child: Container(
                  width: dp(160),
                  height: dp(160),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: SereneColors.amber),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Text('12', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w900, fontSize: dp(56), color: SereneColors.ground)),
                    Text('day streak', style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: dp(24), color: SereneColors.ground)),
                  ]),
                ),
              ),
            ]),
          ),
          SizedBox(height: dp(32)),
          SettingsGroup(children: [
            NavRow(grouped: true, icon: SereneIcons.barChart, title: 'Stats', onTap: () {}),
            NavRow(grouped: true, icon: SereneIcons.star, title: 'Recap 2026', subtitle: 'Your year in music', onTap: () {}),
          ]),
        ]),
      ),
    );
  }
}

void main() {
  compareTest('design-profile', () => const ProfileMock(), mockup: '01-profile');
}
