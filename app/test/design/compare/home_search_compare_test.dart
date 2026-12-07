// Home and Search (board 05) rebuilt from design-system widgets only, with the
// mockup's made-up content: checks capsules, round tiles, the stat pill, the search
// field, chips, the top result and compact song rows.
import 'package:flutter/material.dart';
import 'package:serene_music/design/design.dart';

import '../../../tool/compare/harness.dart';

Widget _frame(int nav, List<Widget> children) => SereneScaffold(
      tint: SereneColors.tint,
      miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.377),
      nav: SereneNavBar(index: nav, onChanged: (_) {}),
      body: ListView(physics: const NeverScrollableScrollPhysics(), padding: EdgeInsets.only(top: SereneSpace.screenTop), children: children),
    );

Widget _g(Widget w) => Padding(padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: w);

class HomeMock extends StatelessWidget {
  const HomeMock({super.key});
  @override
  Widget build(BuildContext context) => _frame(0, [
        _g(Row(children: [
          Transform.translate(offset: Offset(-dp(8), 0), child: SereneLogo(size: dp(84))),
          SizedBox(width: dp(16) - dp(8)),
          Text('Good evening', style: SereneType.title),
        ])),
        SizedBox(height: dp(28)),
        ChipRow(labels: const ['All', 'Mixes', 'Playlists', 'Albums', 'Artists'], selected: 0, onSelected: (_) {}),
        SizedBox(height: dp(36)),
        const SectionHeader(title: 'Made for you'),
        SizedBox(height: dp(20)),
        SizedBox(
          height: SereneSpace.capsuleH,
          child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), children: [
            const CapsuleCard(title: 'Daily Mix 1', subtitle: 'Mara Ellis +4', tint: Color(0xFF123F48), cover: SereneCover.lowTide, downloaded: true),
            SizedBox(width: dp(30)),
            const CapsuleCard(title: 'Daily Mix 2', subtitle: 'Ossie Reed +5', tint: Color(0xFF45182A), cover: SereneCover.lantern),
            SizedBox(width: dp(30)),
            const CapsuleCard(title: 'Daily Mix 3', subtitle: 'Quiet Hours +3', tint: Color(0xFF1C2848), cover: SereneCover.north, downloaded: true),
            SizedBox(width: dp(30)),
            const CapsuleCard(title: 'Daily Mix 4', subtitle: 'Juno Vale +4', tint: Color(0xFF18361F), cover: SereneCover.bloom),
          ]),
        ),
        SizedBox(height: dp(36)),
        const SectionHeader(title: 'Recently played'),
        SizedBox(height: dp(18)),
        _g(Row(children: [
          const AlbumCard(title: 'Low Tide', cover: SereneCover.lowTide, downloaded: true),
          SizedBox(width: dp(40)),
          AlbumCard(title: 'Liked Songs', cover: SereneCover.liked, icon: SereneIcons.heartCover, iconSize: dp(60), iconColor: SereneColors.ink),
          SizedBox(width: dp(40)),
          const AlbumCard(title: 'Mara Ellis', cover: SereneCover.artist),
          SizedBox(width: dp(40)),
          const AlbumCard(title: 'Dust Songs', cover: SereneCover.dust, downloaded: true),
        ])),
        SizedBox(height: dp(36)),
        _g(const StatPill(
          label: 'This week',
          value: '6 h 40 min',
          caption: 'Phone 4 h 55 min · PC 1 h 45 min',
          trailing: ListeningBars(values: [54 / 120, 82 / 120, 40 / 120, 100 / 120, 64 / 120, 90 / 120, 116 / 120]),
        )),
      ]);
}

class SearchMock extends StatelessWidget {
  const SearchMock({super.key});
  @override
  Widget build(BuildContext context) => _frame(1, [
        _g(Text('Search', style: SereneType.title)),
        SizedBox(height: dp(24)),
        _g(SearchField(controller: TextEditingController(text: 'drift'), onClear: () {})),
        SizedBox(height: dp(24)),
        ChipRow(labels: const ['All', 'Songs', 'Albums', 'Artists', 'Playlists'], selected: 0, onSelected: (_) {}),
        SizedBox(height: dp(34)),
        const SectionHeader(title: 'Top result'),
        SizedBox(height: dp(16)),
        _g(const TopResultCard(title: 'Drift Line', subtitle: 'Song · Mara Ellis', cover: SereneCover.lowTide, playing: true, downloaded: true)),
        SizedBox(height: dp(34)),
        const SectionHeader(title: 'Songs'),
        SizedBox(height: dp(6)),
        _g(const Column(children: [
          TrackRow(title: 'Drift Line (Live)', artist: 'Song · Mara Ellis', coverArt: SereneCover.lowTide, duration: '4:51', compact: true),
          TrackRow(title: 'Driftwood', artist: 'Song · Juno Vale', coverArt: SereneCover.bloom, duration: '3:26', compact: true, downloaded: true),
          TrackRow(title: 'Drifting Home', artist: 'Song · Ossie Reed', coverArt: SereneCover.lantern, duration: '4:05', compact: true),
          TrackRow(title: 'Slow Drift', artist: 'Song · Linnea Park', coverArt: SereneCover.dust, duration: '3:58', compact: true, downloaded: true),
        ])),
        SizedBox(height: dp(30)),
        const SectionHeader(title: 'Albums and playlists'),
        SizedBox(height: dp(16)),
        _g(Row(children: [
          AlbumCard(title: 'Low Tide', cover: SereneCover.lowTide, coverSize: dp(120), downloaded: true),
          SizedBox(width: dp(40)),
          AlbumCard(title: 'Driftwood Days', cover: SereneCover.ember, coverSize: dp(120)),
          SizedBox(width: dp(40)),
          AlbumCard(title: 'Night Drift', cover: SereneCover.mist, coverSize: dp(120), downloaded: true),
          SizedBox(width: dp(40)),
          AlbumCard(title: 'Drift Radio', cover: SereneCover.north, coverSize: dp(120)),
        ])),
      ]);
}

void main() {
  compareTest('design-home', () => const HomeMock(), mockup: '05-home-online');
  compareTest('design-search', () => const SearchMock(), mockup: '05-search-online');
}
