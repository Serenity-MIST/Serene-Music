// Home polish (fix round 2): the current Home, built from the existing widgets, next to
// a Home that uses the new pieces (backdrop, Made for you hero, Jump back in grid,
// stagger) with the same made-up content. Writes build/screens/compare/home-polish.png
// (current | polished) and each render alone in build/screens/.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';
import 'home_search_compare_test.dart' show HomeMock;

const _tall = 2700.0;

Widget _g(Widget w) => Padding(padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: w);

class PolishedHomeMock extends StatelessWidget {
  const PolishedHomeMock({super.key});

  @override
  Widget build(BuildContext context) => SereneScaffold(
        tint: SereneCover.lowTide.tint,
        miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', cover: SereneCover.lowTide, progress: 0.377),
        nav: SereneNavBar(index: 0, onChanged: (_) {}),
        body: ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.only(top: SereneSpace.screenTop),
          children: [
            HomeBackdrop(
              colors: const SereneCoverColors(tint: Color(0xFF0F4A55), accent: Color(0xFFF2A541), accent2: Color(0xFFF6C27A)),
              height: dp(1100),
              child: SereneStagger(children: [
                _g(Row(children: [
                  Transform.translate(offset: Offset(-dp(8), 0), child: SereneLogo(size: dp(84))),
                  SizedBox(width: dp(16) - dp(8)),
                  Text('Good evening', style: SereneType.title),
                ])),
                SizedBox(height: dp(28)),
                ChipRow(labels: const ['All', 'Mixes', 'Playlists', 'Albums', 'Artists'], selected: 0, onSelected: (_) {}),
                SizedBox(height: dp(36)),
                const MadeForYouCarousel(items: [
                  MadeForYouItem(title: 'Daily Mix 1', subtitle: 'Mara Ellis, Juno Vale, Quiet Hours and more', label: 'Made for you · updated today', cover: SereneCover.lowTide),
                  MadeForYouItem(title: 'Daily Mix 2', subtitle: 'Ossie Reed, Linnea Park and more', cover: SereneCover.lantern),
                  MadeForYouItem(title: 'Daily Mix 3', subtitle: 'Quiet Hours, Mara Ellis and more', cover: SereneCover.north),
                ]),
              ]),
            ),
            SizedBox(height: dp(40)),
            const SectionHeader(title: 'Jump back in'),
            SizedBox(height: dp(20)),
            JumpBackInGrid(items: const [
              JumpBackInItem(title: 'Low Tide', subtitle: 'Album', cover: SereneCover.lowTide, playing: true),
              JumpBackInItem(title: 'Liked Songs', subtitle: '212 songs', cover: SereneCover.liked),
              JumpBackInItem(title: 'Mara Ellis', subtitle: 'Artist', cover: SereneCover.artist),
              JumpBackInItem(title: 'Dust Songs', subtitle: 'Playlist', cover: SereneCover.dust),
              JumpBackInItem(title: 'Night Drift', cover: SereneCover.mist),
              JumpBackInItem(title: 'Driftwood Days', subtitle: 'Album', cover: SereneCover.ember),
              JumpBackInItem(title: 'Quiet Hours', subtitle: 'Artist', cover: SereneCover.north),
              JumpBackInItem(title: 'Bloom Radio', cover: SereneCover.bloom),
            ], animateIndicator: false),
            SizedBox(height: dp(40)),
            const SectionHeader(title: 'More mixes'),
            SizedBox(height: dp(20)),
            SizedBox(
              height: SereneSpace.capsuleH,
              child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), children: [
                const CapsuleCard(title: 'Daily Mix 2', subtitle: 'Ossie Reed +5', tint: Color(0xFF45182A), cover: SereneCover.lantern),
                SizedBox(width: dp(30)),
                const CapsuleCard(title: 'Daily Mix 3', subtitle: 'Quiet Hours +3', tint: Color(0xFF1C2848), cover: SereneCover.north, downloaded: true),
                SizedBox(width: dp(30)),
                const CapsuleCard(title: 'Daily Mix 4', subtitle: 'Juno Vale +4', tint: Color(0xFF18361F), cover: SereneCover.bloom),
              ]),
            ),
            SizedBox(height: dp(40)),
            _g(const StatPill(
              label: 'This week',
              value: '6 h 40 min',
              caption: 'Phone 4 h 55 min · PC 1 h 45 min',
              trailing: ListeningBars(values: [54 / 120, 82 / 120, 40 / 120, 100 / 120, 64 / 120, 90 / 120, 116 / 120]),
            )),
          ],
        ),
      );
}

void main() {
  testWidgets('compare home-polish: current Home | polished Home', (t) async {
    final before = await renderPhone(t, const HomeMock(), height: _tall);
    final after = await renderPhone(t, const PolishedHomeMock(), height: _tall);
    final (sheet) = await t.runAsync(() async {
      const gap = 24.0, head = 96.0;
      final w = before.width, h = before.height;
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawRect(Rect.fromLTWH(0, 0, w * 2 + gap, h + head), Paint()..color = const Color(0xFF000000));
      void label(String s, double x) {
        final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontFamily: 'Inter', fontSize: 40, fontWeight: FontWeight.w700))
          ..pushStyle(ui.TextStyle(color: SereneColors.ink))
          ..addText(s);
        c.drawParagraph(pb.build()..layout(ui.ParagraphConstraints(width: w.toDouble())), Offset(x + 20, 26));
      }

      label('Current Home', 0);
      label('Polished Home: backdrop, hero, Jump back in, stagger', w + gap);
      c.drawImage(before, Offset(0, head), Paint());
      c.drawImage(after, Offset(w + gap, head), Paint());
      final img = await rec.endRecording().toImage((w * 2 + gap).round(), (h + head).round());
      return img.toByteData(format: ui.ImageByteFormat.png);
    });
    final out = File('$screensDir/compare/home-polish.png')..parent.createSync(recursive: true);
    out.writeAsBytesSync(sheet!.buffer.asUint8List());
    for (final (name, img) in [('home-polish-before', before), ('home-polish-after', after)]) {
      final bytes = await t.runAsync(() => img.toByteData(format: ui.ImageByteFormat.png));
      File('$screensDir/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    }
    expect(out.existsSync(), isTrue);
  });
}
