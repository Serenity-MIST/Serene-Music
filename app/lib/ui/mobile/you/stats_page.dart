import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../browse/actions.dart' show errorText, playCollection;
import '../browse/nav.dart' show openAlbum, openArtist;
import '../../../design/desktop/pc_kit.dart';
import 'history_page.dart';
import '../ask/story_page.dart';
import 'recap_page.dart';
import 'stats_motion.dart';
import 'stats_widgets.dart';
import 'you_common.dart';
import 'you_providers.dart';
import '../../desktop/pages/pc_page.dart';
import '../../desktop/pages/pc_stats.dart';

/// Plays the top songs of the stats from [start] on.
void playTopSong(BuildContext context, WidgetRef ref, api.StatsSummary s, api.Track start) =>
    playCollection(context, ref, tracks: [for (final t in s.topTracks) t.track], ctx: const api.PlayContext(contextType: api.ContextType.other, title: 'Top songs'), start: start);

/// A genre has no page: it plays a mix of the songs of it.
Future<void> playGenre(BuildContext context, WidgetRef ref, String name) async {
  try {
    final songs = await ref.read(genreSongsProvider)(name);
    if (!context.mounted) return;
    if (songs.isEmpty) return showSereneMessage(context, 'No songs to play from $name yet.');
    await playCollection(context, ref, tracks: songs, ctx: api.PlayContext(contextType: api.ContextType.other, title: name));
  } catch (e) {
    if (context.mounted) showSereneMessage(context, errorText(e, "Couldn't play $name. Try again."));
  }
}

final genreSongsProvider = Provider<Future<List<api.Track>> Function(String name)>((ref) => (name) => api.genreMix(genre: name, limit: 100));

const statsPeriodLabels = ['Today', 'Week', 'Month', 'Year', 'All'];

/// The index of a picked range (the "Pick dates" button under the tabs).
const statsCustomIndex = 5;
const statsPeriodKinds = [
  api.StatsPeriodKind.today,
  api.StatsPeriodKind.thisWeek,
  api.StatsPeriodKind.thisMonth,
  api.StatsPeriodKind.thisYear,
  api.StatsPeriodKind.allTime,
];
const _heading = ['Today', 'This week', 'This month', 'This year', 'All time'];

class StatsPage extends ConsumerStatefulWidget {
  const StatsPage({super.key, this.initial = 1});
  final int initial;
  @override
  ConsumerState<StatsPage> createState() => _StatsPageState();
}

class _StatsPageState extends ConsumerState<StatsPage> {
  late int _period = widget.initial.clamp(0, statsPeriodKinds.length - 1);
  int _top = 0;
  DateTimeRange? _range;
  api.StatsSummary? _last;
  List<int> _lastBars = List<int>.filled(7, 0);

  /// The days the chosen period covers, as unix ms [from, to) by the phone's clock.
  ({int from, int to}) get _dayRange {
    if (_period == statsCustomIndex && _range != null) {
      final e = _range!.end;
      return (from: DateTime(_range!.start.year, _range!.start.month, _range!.start.day).millisecondsSinceEpoch, to: DateTime(e.year, e.month, e.day + 1).millisecondsSinceEpoch);
    }
    final n = DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final (a, b) = switch (_period) {
      0 => (today, DateTime(n.year, n.month, n.day + 1)),
      1 => (DateTime(n.year, n.month, n.day - (n.weekday - 1)), DateTime(n.year, n.month, n.day - (n.weekday - 1) + 7)),
      2 => (DateTime(n.year, n.month), DateTime(n.year, n.month + 1)),
      3 => (DateTime(n.year), DateTime(n.year + 1)),
      _ => (DateTime(1970), DateTime(n.year, n.month, n.day + 1)),
    };
    return (from: a.millisecondsSinceEpoch, to: b.millisecondsSinceEpoch);
  }

  Future<void> _pick() async {
    final r = await ref.read(dateRangePickerProvider)(context, _range);
    if (r == null || !mounted) return;
    setState(() {
      _range = r;
      _period = statsCustomIndex;
    });
  }

  void _choose(int i) {
    if (i == statsCustomIndex) {
      if (_range == null) {
        _pick();
      } else {
        setState(() => _period = i);
      }
      return;
    }
    setState(() => _period = i);
  }

  String get _title => _period == statsCustomIndex ? (_range == null ? 'Custom' : rangeLabel(_range!)) : _heading[_period];

  @override
  Widget build(BuildContext context) {
    final custom = _period == statsCustomIndex && _range != null;
    final AsyncValue<api.StatsSummary> stats = custom
        ? ref.watch(statsRangeProvider((from: _range!.start.millisecondsSinceEpoch, to: _range!.end.add(const Duration(days: 1)).millisecondsSinceEpoch - 1)))
        : ref.watch(statsProvider(statsPeriodKinds[_period.clamp(0, statsPeriodKinds.length - 1)]));
    final days = ref.watch(playsByDayProvider(_dayRange)).value;
    if (days != null) _lastBars = weekdayMinutes(days);
    final fresh = stats.value;
    if (fresh != null) _last = fresh;
    if (isDesktop) return _pc(stats);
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
                StaggerIn(index: 0, child: SegmentedChoice(options: statsPeriodLabels, selected: _period, onChanged: _choose)),
                Padding(
                  padding: EdgeInsets.only(top: pageGap(20)),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: _period == statsCustomIndex && _range != null
                        ? SereneTag(rangeLabel(_range!), key: const Key('rangeChip'), icon: SereneIcons.edit, onTap: _pick)
                        : SereneTag('Pick dates', key: const Key('pickDates'), icon: SereneIcons.edit, onTap: () => _choose(statsCustomIndex)),
                  ),
                ),
                StaggerIn(
                  index: 1,
                  // While the next period loads the last one stays, so numbers and bars glide to the new values.
                  child: fresh == null && _last != null && stats.isLoading
                      ? _content(_last!)
                      : asyncBody<api.StatsSummary>(stats, _content, loading: SizedBox(height: dp(600)), onRetry: () {
                          ref.invalidate(statsProvider);
                          ref.invalidate(statsRangeProvider);
                        }),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The PC's own page: everything side by side, across the window.
  Widget _pc(AsyncValue<api.StatsSummary> stats) {
    Widget body(api.StatsSummary s) => PcStatsBody(stats: s, weekdays: _lastBars, devices: ref.watch(devicesProvider).value ?? const <api.Device>[]);
    void open(Widget page) => pushYou<void>(context, page, inTab: true);
    return PcPage(
      slivers: [
        SliverToBoxAdapter(
          child: PcTitle(
            'Stats',
            bottom: 12,
            trailing: [
              PcButton('History', key: const Key('historyRow'), icon: SereneIcons.clock, quiet: true, onTap: () => open(const HistoryPage())),
              PcButton('Your music story', key: const Key('musicStoryRow'), icon: SereneIcons.sparkles, quiet: true, onTap: () => open(const StoryPage())),
              PcButton('All-time Wrapped', key: const Key('allTimeWrappedRow'), icon: SereneIcons.star, quiet: true, onTap: () => open(const RecapPage(allTime: true))),
            ],
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, 0, PcSize.gutter, px(16)),
            child: Wrap(
              spacing: px(8),
              runSpacing: px(8),
              children: [
                PcDropdown<int>(
                  name: 'Time',
                  options: [
                    for (final (i, h) in _heading.indexed) (i, h),
                    if (_range != null) (statsCustomIndex, rangeLabel(_range!)),
                  ],
                  value: _period,
                  onChanged: _choose,
                ),
                PcButton('Pick dates', key: const Key('pickDates'), icon: SereneIcons.edit, quiet: true, onTap: _pick),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: stats.value == null && _last != null && stats.isLoading
              ? body(_last!)
              : asyncBody<api.StatsSummary>(stats, body, loading: SizedBox(height: px(480)), onRetry: () {
                  ref.invalidate(statsProvider);
                  ref.invalidate(statsRangeProvider);
                }),
        ),
      ],
    );
  }

  Widget _content(api.StatsSummary s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(height: pageGap(34)),
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: dp(250), minWidth: double.infinity),
          child: Stack(
            children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_title, style: SereneType.meta),
                SizedBox(height: pageGap(4)),
                CountUpText(
                  key: const Key('statsTotal'),
                  value: s.totals.total.ms.toInt(),
                  format: (ms) => sereneLength(lengthFromMs(ms)),
                  finalText: s.totals.total.text,
                  style: SereneType.hero,
                ),
                SizedBox(height: pageGap(24)),
                DeviceSplit(totals: s.totals, devices: ref.watch(devicesProvider).value ?? const <api.Device>[]),
              ]),
              Positioned(right: 0, top: 0, child: StreakDisc(days: s.streaks.currentDays, size: dp(170))),
            ],
          ),
        ),
        SizedBox(height: pageGap(30)),
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          Expanded(child: Text('When you listen', style: SereneType.section)),
          Text('Hour by day', style: SereneType.meta),
        ]),
        SizedBox(height: pageGap(14)),
        HeatmapGrid(heatmap: s.heatmap),
        SizedBox(height: pageGap(30)),
        Text('By weekday', style: SereneType.section),
        SizedBox(height: pageGap(8)),
        WeekdayBars(minutes: _lastBars, today: DateTime.now().weekday - 1),
        SizedBox(height: pageGap(26)),
        Text('Top ${_title.toLowerCase()}', style: SereneType.section),
        SizedBox(height: pageGap(18)),
        ChipRow(
          labels: const ['Songs', 'Artists', 'Albums', 'Genres'],
          selected: _top,
          onSelected: (i) => setState(() => _top = i),
          padding: EdgeInsets.zero,
        ),
        SizedBox(height: pageGap(6)),
        ..._rows(s),
        SizedBox(height: pageGap(30)),
        SettingsGroup(children: [
          NavRow(
            key: const Key('historyRow'),
            grouped: true,
            icon: SereneIcons.clock,
            title: 'Listening history',
            subtitle: 'Recent plays. Remove one, or pause history',
            onTap: () => pushYou<void>(context, const HistoryPage(), inTab: true),
          ),
          NavRow(
            key: const Key('musicStoryRow'),
            grouped: true,
            icon: SereneIcons.sparkles,
            title: 'Your music story',
            subtitle: 'The last 7 days, or this year, in words',
            onTap: () => pushYou<void>(context, const StoryPage(), inTab: true),
          ),
          NavRow(
            key: const Key('allTimeWrappedRow'),
            grouped: true,
            icon: SereneIcons.star,
            title: 'Your all-time Wrapped',
            subtitle: 'Your whole history as a story',
            onTap: () => pushYou<void>(context, const RecapPage(allTime: true), inTab: true),
          ),
        ]),
      ],
    );
  }

  List<Widget> _rows(api.StatsSummary s) {
    final rows = switch (_top) {
      0 => [for (final t in s.topTracks) (t.rank, t.track.title, t.track.artistDisplay, t.plays, t.track.artworkUrl, t.track.id, () => playTopSong(context, ref, s, t.track))],
      1 => [for (final t in s.topArtists) (t.rank, t.artist.name, null as String?, t.plays, t.artist.artworkUrl, t.artist.id, () => openArtist(context, t.artist.id, name: t.artist.name))],
      2 => [for (final t in s.topAlbums) (t.rank, t.album.title, t.album.artistDisplay as String?, t.plays, t.album.artworkUrl, t.album.id, () => openAlbum(context, t.album.id))],
      _ => [for (final t in s.topGenres) (t.rank, t.name, null as String?, t.plays, null as String?, null as String?, () => playGenre(context, ref, t.name))],
    };
    if (rows.isEmpty) return [const NoteLine('Nothing here yet. Play something and it shows up.')];
    return [
      for (final r in rows)
        StatRow(
          rank: r.$1,
          title: r.$2,
          subtitle: r.$3,
          cover: _top == 3 ? null : statCover(r.$5, id: r.$6),
          trailing: '${r.$4} ${r.$4 == 1 ? 'play' : 'plays'}',
          onTap: r.$7,
        ),
    ];
  }
}


/// '12 Nov - 8 Dec' (the year too when it is not this year).
String rangeLabel(DateTimeRange r) {
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String d(DateTime t) => '${t.day} ${m[t.month - 1]}${t.year == DateTime.now().year ? '' : ' ${t.year}'}';
  return '${d(r.start)} - ${d(r.end)}';
}
