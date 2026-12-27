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
    final songs = [for (final t in s.topTracks) t.track];
    int most(Iterable<int> plays) => plays.fold(1, (a, b) => a > b ? a : b);
    void playTop(api.TopTrack t) => playCollection(context, ref, tracks: songs, ctx: api.PlayContext(contextType: api.ContextType.other, title: 'Top songs'), start: t.track);
    final tops = [
      _Top('Songs', [
        for (final t in s.topTracks)
          _TopRow(t.rank, t.track.title, t.track.artistDisplay, t.plays, most(s.topTracks.map((x) => x.plays)), statCover(t.track.artworkUrl, id: t.track.id, size: px(44)), () => playTop(t)),
      ]),
      _Top('Artists', [
        for (final t in s.topArtists) _TopRow(t.rank, t.artist.name, t.time.text, t.plays, most(s.topArtists.map((x) => x.plays)), statCover(t.artist.artworkUrl, id: t.artist.id, size: px(44)), () => openArtist(context, t.artist.id, name: t.artist.name)),
      ]),
      _Top('Albums', [
        for (final t in s.topAlbums) _TopRow(t.rank, t.album.title, t.album.artistDisplay, t.plays, most(s.topAlbums.map((x) => x.plays)), statCover(t.album.artworkUrl, id: t.album.id, size: px(44)), () => openAlbum(context, t.album.id)),
      ]),
      _Top('Genres', [for (final t in s.topGenres) _TopRow(t.rank, t.name, t.time.text, t.plays, most(s.topGenres.map((x) => x.plays)), null, null)]),
    ];
    final song = s.topTracks.firstOrNull, artist = s.topArtists.firstOrNull, album = s.topAlbums.firstOrNull;
    final firsts = [
      if (artist != null) _First('Top artist', artist.artist.name, sereneCount(artist.plays, 'play'), artist.artist.artworkUrl, artist.artist.id, () => openArtist(context, artist.artist.id, name: artist.artist.name)),
      if (song != null) _First('Top song', song.track.title, '${song.track.artistDisplay} · ${sereneCount(song.plays, 'play')}', song.track.artworkUrl, song.track.id, () => playTop(song)),
      if (album != null) _First('Top album', album.album.title, '${album.album.artistDisplay} · ${sereneCount(album.plays, 'play')}', album.album.artworkUrl, album.album.id, () => openAlbum(context, album.album.id)),
    ];
    final facts = [
      ('${s.totals.plays}', s.totals.plays == 1 ? 'song played' : 'songs played'),
      ('${s.streaks.currentDays}', s.streaks.currentDays == 1 ? 'day in a row' : 'days in a row'),
      if (s.streaks.longestDays > 0) ('${s.streaks.longestDays}', 'your longest run'),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
      child: LayoutBuilder(
        builder: (context, box) {
          final wide = box.maxWidth >= px(780);
          final across = box.maxWidth >= px(1180) ? 4 : wide ? 2 : 1;
          final heat = _Part('When you listen', LayoutBuilder(builder: (_, b) => HeatmapGrid(heatmap: s.heatmap, width: b.maxWidth.clamp(0.0, px(900)))));
          final week = _Part('By weekday', WeekdayBars(minutes: weekdays, today: DateTime.now().weekday - 1, height: px(140)));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The number the page is about, with what it is made of beside it.
              Padding(
                padding: EdgeInsets.only(top: px(12), bottom: px(28)),
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.end,
                  spacing: px(56),
                  runSpacing: px(16),
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('You listened for', style: PcType.row.copyWith(color: SereneColors.ink80)),
                        Text(s.totals.total.text, key: const Key('statsTotal'), style: PcBigName.style((wide ? 52 : 40) * PcLook.big.value.by).tabular),
                        if (split.isNotEmpty) Text([for (final d in split) '${d.label} ${d.text}'].join(' · '), style: PcType.row.copyWith(color: SereneColors.ink80)),
                      ],
                    ),
                    for (final (n, what) in facts)
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [Text(n, style: PcType.hero.tabular), Text(what, style: PcType.row.copyWith(color: SereneColors.ink80))],
                      ),
                  ],
                ),
              ),
              if (firsts.isNotEmpty) PcAcross(across: wide ? firsts.length : 1, gap: 16, children: firsts),
              SizedBox(height: px(16)),
              if (wide)
                _Side(first: heat, second: week)
              else ...[heat, SizedBox(height: px(16)), week],
              SizedBox(height: px(16)),
              PcAcross(across: across, gap: 16, children: tops),
            ],
          );
        },
      ),
    );
  }
}

/// Two parts side by side.
class _Side extends StatelessWidget {
  const _Side({required this.first, required this.second});
  final Widget first, second;
  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [Expanded(flex: 11, child: first), SizedBox(width: px(16)), Expanded(flex: 10, child: second)],
  );
}

/// What you played most, on a card in its own colour.
class _First extends StatelessWidget {
  const _First(this.what, this.name, this.under, this.art, this.id, this.onTap);
  final String what, name, under, id;
  final String? art;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => PcTap(
      onTap: onTap,
      radius: PcRadius.panel,
      label: '$what, $name, $under',
      child: PcToneBox(
        padding: EdgeInsets.all(px(20)),
        child: LayoutBuilder(
          builder: (context, box) => Row(
            children: [
              statCover(art, id: id, size: px(box.maxWidth < px(260) ? 64 : 84)),
              SizedBox(width: px(20)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(what, style: PcType.cell.copyWith(color: SereneColors.ink80)),
                    SizedBox(height: px(4)),
                    Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.section),
                    SizedBox(height: px(4)),
                    Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell.copyWith(color: SereneColors.ink80)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(color: PcColors.card, borderRadius: PcRadius.panel),
    padding: EdgeInsets.fromLTRB(px(20), px(16), px(20), px(20)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [Semantics(header: true, child: Text(name, style: PcType.part.copyWith(fontSize: px(18)))), SizedBox(height: px(14)), child],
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
  const _TopRow(this.rank, this.title, this.under, this.plays, this.most, this.cover, this.onTap);

  /// [most]: the plays of the first in the list, for the length of the line.
  final int rank, plays, most;
  final String title, under;
  final Widget? cover;
  final VoidCallback? onTap;
  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: EdgeInsets.symmetric(vertical: px(6)),
      child: Row(
        children: [
          SizedBox(width: px(26), child: Text('$rank', style: PcType.rowStrong.tabular.copyWith(color: rank == 1 ? SereneColors.ink : PcColors.quiet))),
          if (cover != null) ...[cover!, SizedBox(width: px(12))],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.rowStrong)),
                    SizedBox(width: px(8)),
                    Text(sereneCount(plays, 'play'), style: PcType.meta.tabular),
                  ],
                ),
                if (under.isNotEmpty) Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
                SizedBox(height: px(5)),
                ClipRRect(
                  borderRadius: BorderRadius.circular(px(2)),
                  child: ColoredBox(
                    color: PcColors.line,
                    child: FractionallySizedBox(alignment: Alignment.centerLeft, widthFactor: (plays / most).clamp(0.0, 1.0), child: SizedBox(height: px(3), child: const ColoredBox(color: SereneColors.ink70))),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return onTap == null ? row : PcTap(onTap: onTap, label: '$title, ${sereneCount(plays, 'play')}', child: row);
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
