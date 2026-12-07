import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'stats_widgets.dart';
import 'you_common.dart';
import 'you_providers.dart';

const statsPeriodLabels = ['Today', 'Week', 'Month', 'Year'];
const statsPeriodKinds = [
  api.StatsPeriodKind.today,
  api.StatsPeriodKind.thisWeek,
  api.StatsPeriodKind.thisMonth,
  api.StatsPeriodKind.thisYear,
];
const _heading = ['Today', 'This week', 'This month', 'This year'];

class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key, this.initial = 1});
  final int initial;
  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> {
  late int _period = widget.initial.clamp(0, statsPeriodKinds.length - 1);
  int _top = 0;

  @override
  Widget build(BuildContext context) {
    final kind = statsPeriodKinds[_period];
    final stats = ref.watch(statsProvider(kind));
    // Opens inside the Profile tab: the shell keeps the mini player and nav (board 03).
    return SereneScaffold(
      tint: SereneColors.tint,
      body: Column(
        children: [
          SizedBox(height: dp(30)),
          PageHeader(title: 'Stats', onBack: () => Navigator.of(context).maybePop()),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(28), SereneSpace.gutter, dp(24)),
              children: [
                StaggerIn(index: 0, child: SegmentedChoice(options: statsPeriodLabels, selected: _period, onChanged: (i) => setState(() => _period = i))),
                StaggerIn(
                  index: 1,
                  child: asyncBody<api.StatsSummary>(stats, _content, loading: SizedBox(height: dp(600)), onRetry: () => ref.invalidate(statsProvider(kind))),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _content(api.StatsSummary s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: dp(34)),
        SizedBox(
          width: double.infinity,
          height: dp(250),
          child: Stack(
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_heading[_period], style: SereneType.meta),
                SizedBox(height: dp(4)),
                Text(s.totals.total.text, key: const Key('statsTotal'), style: SereneType.hero),
                SizedBox(height: dp(24)),
                DeviceSplit(totals: s.totals),
              ]),
              Positioned(right: 0, top: 0, child: StreakDisc(days: s.streaks.currentDays, size: dp(170))),
            ],
          ),
        ),
        SizedBox(height: dp(30)),
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text('When you listen', style: SereneType.section)),
          Text('Hour by day', style: SereneType.meta),
        ]),
        SizedBox(height: dp(14)),
        HeatmapGrid(heatmap: s.heatmap),
        SizedBox(height: dp(26)),
        Text('Top ${_heading[_period].toLowerCase()}', style: SereneType.section),
        SizedBox(height: dp(18)),
        ChipRow(
          labels: const ['Songs', 'Artists', 'Albums', 'Genres'],
          selected: _top,
          onSelected: (i) => setState(() => _top = i),
          padding: EdgeInsets.zero,
        ),
        SizedBox(height: dp(6)),
        ..._rows(s),
      ],
    );
  }

  List<Widget> _rows(api.StatsSummary s) {
    final rows = switch (_top) {
      0 => [for (final t in s.topTracks) (t.rank, t.track.title, t.track.artistDisplay, t.plays, t.track.artworkUrl, t.track.id)],
      1 => [for (final t in s.topArtists) (t.rank, t.artist.name, null as String?, t.plays, t.artist.artworkUrl, t.artist.id)],
      2 => [for (final t in s.topAlbums) (t.rank, t.album.title, t.album.artistDisplay as String?, t.plays, t.album.artworkUrl, t.album.id)],
      _ => [for (final t in s.topGenres) (t.rank, t.name, null as String?, t.plays, null as String?, null as String?)],
    };
    if (rows.isEmpty) return [const NoteLine('Nothing here yet. Play something and it shows up.')];
    return [
      for (final r in rows)
        StatRow(
          rank: r.$1,
          title: r.$2,
          subtitle: r.$3,
          cover: _top == 3 ? null : statCover(r.$5, id: r.$6, size: dp(88)),
          trailing: '${r.$4} ${r.$4 == 1 ? 'play' : 'plays'}',
        ),
    ];
  }
}

