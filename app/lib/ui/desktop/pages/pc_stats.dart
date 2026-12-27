/// Stats and Listening history as the PC lays them out: across the whole page. What
/// they show and load is the shared pages' own (`stats_page.dart`, `history_page.dart`).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../mobile/browse/actions.dart' show playCollection;
import '../../mobile/browse/nav.dart' show openAlbum, openArtist;
import '../../mobile/you/device_types.dart';
import '../../mobile/you/stats_motion.dart';
import '../../mobile/you/stats_widgets.dart';
import '../../mobile/you/you_backend.dart' show PlayEntry;
import '../pc_data.dart' show clockWords, dayWords;
import 'pc_page.dart';

/// What the listening adds up to, for the chosen time.
class PcStatsBody extends ConsumerWidget {
  const PcStatsBody({super.key, required this.stats, required this.weekdays, required this.devices});
  final api.StatsSummary stats;
  final List<int> weekdays;
  final List<api.Device> devices;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = stats;
    final split = typeBreakdown(s.totals.perDevice, devices) ?? const <TypeTotal>[];
    final figures = [
      _Figure(name: 'Listened', value: s.totals.total.text, under: [for (final d in split) '${d.label} ${d.text}'].join(', '), valueKey: const Key('statsTotal')),
      _Figure(name: 'Songs played', value: '${s.totals.plays}'),
      _Figure(name: 'Days in a row', value: '${s.streaks.currentDays}', under: s.streaks.longestDays > 0 ? 'Longest: ${s.streaks.longestDays}' : ''),
    ];
    final songs = [for (final t in s.topTracks) t.track];
    final tops = [
      _Top('Songs', [
        for (final t in s.topTracks)
          _TopRow(t.rank, t.track.title, t.track.artistDisplay, t.plays, statCover(t.track.artworkUrl, id: t.track.id, size: px(36)), () => playCollection(context, ref, tracks: songs, ctx: api.PlayContext(contextType: api.ContextType.other, title: 'Top songs'), start: t.track)),
      ]),
      _Top('Artists', [
        for (final t in s.topArtists) _TopRow(t.rank, t.artist.name, t.time.text, t.plays, statCover(t.artist.artworkUrl, id: t.artist.id, size: px(36)), () => openArtist(context, t.artist.id, name: t.artist.name)),
      ]),
      _Top('Albums', [
        for (final t in s.topAlbums) _TopRow(t.rank, t.album.title, t.album.artistDisplay, t.plays, statCover(t.album.artworkUrl, id: t.album.id, size: px(36)), () => openAlbum(context, t.album.id)),
      ]),
      _Top('Genres', [for (final t in s.topGenres) _TopRow(t.rank, t.name, t.time.text, t.plays, null, null)]),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= px(780);
          final across = box.maxWidth >= px(1120) ? 4 : wide ? 2 : 1;
          final heat = _Part('When you listen', LayoutBuilder(builder: (_, b) => HeatmapGrid(heatmap: s.heatmap, width: b.maxWidth.clamp(0.0, px(900)))));
          final week = _Part('By weekday', WeekdayBars(minutes: weekdays, today: DateTime.now().weekday - 1, height: px(128)));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PcAcross(across: wide ? 3 : 1, gap: 16, children: figures),
              if (wide)
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 11, child: heat), SizedBox(width: px(40)), Expanded(flex: 10, child: week)])
              else ...[heat, week],
              PcAcross(across: across, gap: 32, children: tops),
            ],
          );
        },
      ),
    );
  }
}

/// [children] in [across] columns, row by row.
class PcAcross extends StatelessWidget {
  const PcAcross({super.key, required this.across, required this.gap, required this.children});
  final int across;

  /// Between them, in real pixels.
  final double gap;
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var i = 0; i < children.length; i += across)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : px(gap / 2)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var c = 0; c < across; c++) ...[
                if (c > 0) SizedBox(width: px(gap)),
                Expanded(child: i + c < children.length ? children[i + c] : const SizedBox.shrink()),
              ],
            ],
          ),
        ),
    ],
  );
}

class _Part extends StatelessWidget {
  const _Part(this.name, this.child);
  final String name;
  final Widget child;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [PcSection(name, inset: false), child]);
}

class _Figure extends StatelessWidget {
  const _Figure({required this.name, required this.value, this.under = '', this.valueKey});
  final String name, value, under;
  final Key? valueKey;
  @override
  Widget build(BuildContext context) => Container(
    constraints: BoxConstraints(minHeight: px(104)),
    padding: EdgeInsets.all(px(16)),
    decoration: BoxDecoration(color: PcColors.panel, borderRadius: PcRadius.group),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(name, style: PcType.meta),
        SizedBox(height: px(4)),
        Text(value, key: valueKey, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.hero.tabular),
        if (under.isNotEmpty) Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
      ],
    ),
  );
}

class _Top extends StatelessWidget {
  const _Top(this.name, this.rows);
  final String name;
  final List<Widget> rows;
  @override
  Widget build(BuildContext context) => _Part(name, rows.isEmpty ? Text('Nothing here yet.', style: PcType.meta) : Column(children: rows));
}

class _TopRow extends StatelessWidget {
  const _TopRow(this.rank, this.title, this.under, this.plays, this.cover, this.onTap);
  final int rank, plays;
  final String title, under;
  final Widget? cover;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final row = SizedBox(
      height: px(52),
      child: Row(
        children: [
          SizedBox(width: px(24), child: Text('$rank', style: PcType.meta.tabular)),
          if (cover != null) ...[cover!, SizedBox(width: px(12))],
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row),
                if (under.isNotEmpty) Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
              ],
            ),
          ),
          SizedBox(width: px(8)),
          Text(sereneCount(plays, 'play'), style: PcType.meta.tabular),
        ],
      ),
    );
    return onTap == null ? row : PcTap(onTap: onTap, label: title, child: row);
  }
}

/// Every play, newest first, under the day it was played.
class PcHistoryBody extends StatelessWidget {
  const PcHistoryBody({super.key, required this.plays, required this.paused, required this.onPause, required this.onRemove, required this.onEnd, this.instead, this.more = false});
  final List<PlayEntry> plays;
  final bool paused, more;
  final ValueChanged<bool> onPause;

  /// Null when a play can't be removed.
  final ValueChanged<PlayEntry>? onRemove;

  /// The end of the list is near.
  final VoidCallback onEnd;

  /// Shown in place of the list: loading, nothing yet, or what went wrong.
  final Widget? instead;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    String? day;
    for (final p in plays) {
      final d = dayWords(p.playedAtMs);
      if (d != day) rows.add(PcSection(d));
      day = d;
      rows.add(_Play(p, key: ValueKey(p.id), onRemove: onRemove == null ? null : () => onRemove!(p)));
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 600) onEnd();
        return false;
      },
      child: PcPage(
        slivers: [
          SliverToBoxAdapter(child: PcTitle('Listening history', bottom: 4, trailing: [PcCheck('Pause history', value: paused, onChanged: onPause)])),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
              child: Text('While history is paused, what you play stays out of history, stats and mixes. It is the same as a private session.', style: PcType.meta),
            ),
          ),
          if (instead != null)
            SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(PcSize.gutter), child: instead))
          else
            SliverList.builder(itemCount: rows.length, itemBuilder: (_, i) => rows[i]),
          if (more) SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(px(16)), child: Center(child: SizedBox.square(dimension: px(20), child: CircularProgressIndicator(strokeWidth: px(2)))))),
        ],
      ),
    );
  }
}

class _Play extends StatelessWidget {
  const _Play(this.p, {super.key, required this.onRemove});
  final PlayEntry p;
  final VoidCallback? onRemove;
  @override
  Widget build(BuildContext context) {
    final quiet = PcType.cell.copyWith(color: PcColors.quiet).tabular;
    Widget cell(int flex, String s) => Expanded(flex: flex, child: Padding(padding: EdgeInsets.only(right: px(12)), child: Text(s, maxLines: 1, overflow: TextOverflow.ellipsis, style: quiet)));
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
      child: PcTap(
        onTap: () {},
        onMenu: onRemove == null ? null : (at) => showPcMenu(context, at, [PcMenuItem(SereneIcons.close, 'Remove from history', onRemove!)]),
        label: '${p.title}, ${p.subtitle ?? ''}',
        child: SizedBox(
          height: px(44),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: px(12)),
            child: Row(
              children: [
                statCover(p.artworkUrl, id: p.id, size: px(32)),
                SizedBox(width: px(12)),
                Expanded(flex: 5, child: Padding(padding: EdgeInsets.only(right: px(12)), child: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row))),
                cell(4, p.subtitle ?? ''),
                cell(2, p.secondsHeard > 0 ? 'Heard ${sereneDuration(Duration(seconds: p.secondsHeard))}' : ''),
                SizedBox(width: px(48), child: Text(clockWords(p.playedAtMs), style: quiet)),
                SizedBox(width: px(32), child: onRemove == null ? null : PcIcon(SereneIcons.close, name: 'Remove “${p.title}” from history', size: 30, glyph: 13, onTap: onRemove)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
