/// Home: go on with what you were playing, albums you did not finish, your
/// mixes, what you played today and what you added this week.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/player/player_providers.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../mobile/ask/ask_page.dart' show AskPage;
import '../../mobile/browse/actions.dart' show playCollection;
import '../../mobile/browse/async_view.dart';
import '../../mobile/browse/data.dart' show WeekListening;
import '../../mobile/browse/features/home_extras.dart' show homePinsProvider, onThisDayProvider;
import '../../mobile/browse/features/mood_mix.dart' show moodLabels, playMoodMix;
import '../../mobile/browse/features/on_this_day.dart' show onThisDayLine;
import '../../mobile/browse/helpers.dart';
import '../../mobile/browse/nav.dart';
import '../../mobile/browse/pages/home/home_shelves.dart';
import '../../mobile/browse/pages/home/home_widgets.dart' show greetingFor, homeClockProvider;
import '../../mobile/browse/providers.dart';
import '../../mobile/extras/import/import_page.dart';
import '../../mobile/moments/backend.dart' show justPlayProvider;
import '../../mobile/moments/common.dart' show playSet;
import '../../mobile/moments/for_you_page.dart' show ForYouPage;
import '../../mobile/playing/playing_backend.dart';
import '../../mobile/you/history_page.dart';
import '../../mobile/you/music_folders.dart';
import '../../mobile/you/sources_page.dart';
import '../../mobile/you/stats_page.dart' show StatsPage;
import '../../mobile/you/update_card.dart';
import '../../mobile/you/you_backend.dart' show PlayEntry;
import '../../mobile/you/update_install.dart' show updateCardProvider;
import '../../mobile/browse/played_order.dart' show playedOrderProvider;
import '../pc_data.dart';
import '../pc_icons.dart';
import '../pc_items.dart';
import '../pc_nav.dart';
import '../pc_pins.dart';
import '../pc_songs.dart' show showSongMenu;
import '../pc_tiles.dart';
import 'pc_collection.dart' show PcDownloads;
import 'pc_page.dart';
import 'package:serene_music/design/theme/skin.dart';

enum _Show { all, mixes, playlists, albums, artists }

class PcHome extends ConsumerStatefulWidget {
  const PcHome({super.key});
  @override
  ConsumerState<PcHome> createState() => _PcHomeState();
}

class _PcHomeState extends ConsumerState<PcHome> {
  _Show _show = _Show.all;
  bool _asking = false;

  /// Songs picked for this time of the day.
  Future<void> _playNow() async {
    if (_asking) return;
    setState(() => _asking = true);
    try {
      final s = await ref.read(justPlayProvider.future);
      if (!mounted) return;
      if (s.tracks.isEmpty) {
        showSereneMessage(context, 'Play or like a few songs first, then Serene can pick for you.');
      } else {
        await playSet(context, ref, s.tracks, contextId: 'moment:just_play', title: s.title);
      }
    } catch (_) {
      if (mounted) showSereneMessage(context, "Couldn't pick songs just now.");
    } finally {
      if (mounted) setState(() => _asking = false);
    }
  }

  void _shelfMenu(Offset at, String id, List<String> shown) {
    final n = ref.read(homeShelvesProvider.notifier);
    final i = shown.indexOf(id);
    showPcMenu(context, at, [
      PcMenuItem(null, 'Move up', i > 0 ? () => n.move(id, -1, shown) : null),
      PcMenuItem(null, 'Move down', i < shown.length - 1 ? () => n.move(id, 1, shown) : null),
      PcMenuItem(SereneIcons.eyeOff, 'Hide', () => n.hide(id)),
      null,
      PcMenuItem(PcIcons.again, 'Reset Home', n.reset),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final recent = ref.watch(recentProvider);
    final mixes = ref.watch(homeMixesProvider);
    final lists = ref.watch(playlistsProvider);
    final items = PcItems(context, ref);
    final offline = ref.watch(isOfflineProvider);
    // Kept warm: Play now answers at once.
    ref.listen(justPlayProvider, (_, _) {});

    final layout = ref.watch(homeShelvesReadyProvider);
    final waiting = !recent.hasValue && !recent.hasError || !mixes.hasValue && !mixes.hasError || !lists.hasValue && !lists.hasError || layout.isLoading && !layout.hasValue;
    final failed = recent.hasError && mixes.hasError && lists.hasError;
    void retry() {
      ref.invalidate(recentProvider);
      ref.invalidate(homeMixesProvider);
      ref.invalidate(playlistsProvider);
    }

    if (waiting || failed) {
      return PcPage(slivers: [
        const SliverToBoxAdapter(child: PcTitle('Home')),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
            child: SereneAsyncView<bool>(value: failed ? AsyncError(recent.error!, StackTrace.empty) : const AsyncLoading(), failedLabel: 'Couldn’t load Home · Try again', onRetry: retry, builder: (_) => const SizedBox.shrink()),
          ),
        ),
      ]);
    }

    final r = recent.value ?? const <RecentItem>[];
    final m = mixes.value ?? const <Mix>[];
    final p = lists.value ?? const <Playlist>[];
    if (r.isEmpty && m.isEmpty && p.isEmpty) return const _Start();

    return PcPage(
      wash: true,
      washHeight: 400,
      slivers: [
        SliverToBoxAdapter(
          child: PcTitle(greetingFor(ref.watch(homeClockProvider)()), bottom: 8, trailing: [
            PcButton(_asking ? 'Picking songs' : 'Play now', icon: SereneIcons.play, quiet: true, onTap: _asking ? null : _playNow),
            PcButton('For you', icon: SereneIcons.sparkles, quiet: true, onTap: () => pushBrowse<void>(context, const ForYouPage())),
            PcButton('Ask Serene', icon: SereneIcons.search, quiet: true, onTap: () => pushBrowse<void>(context, const AskPage())),
          ]),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(10)),
            child: PcTabs<_Show>(
              tabs: const [(_Show.all, 'Everything'), (_Show.mixes, 'Mixes'), (_Show.playlists, 'Playlists'), (_Show.albums, 'Albums'), (_Show.artists, 'Artists')],
              selected: _show,
              onChanged: (s) => setState(() => _show = s),
              line: false,
            ),
          ),
        ),
        if (offline)
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(PcSize.gutter, px(14), PcSize.gutter, 0),
              child: Row(
                children: [
                  SereneIcon(SereneIcons.cloudOff, size: px(15), color: PcColors.quiet),
                  SizedBox(width: px(8)),
                  Flexible(child: Text('You’re offline. Music on this PC still plays.', style: PcType.cell.copyWith(color: PcColors.quiet))),
                  SizedBox(width: px(8)),
                  PcButton('Open Downloads', quiet: true, onTap: () => ref.read(pcNavProvider).open(const PcDownloads())),
                ],
              ),
            ),
          ),
        ...switch (_show) {
          _Show.all => _everything(items, r, m, mixes.hasError, recent.hasError, retry),
          _Show.mixes => _only('No mixes yet', 'Serene makes them from what you play. Come back after a few songs.', [for (final x in m) items.mix(x)]),
          _Show.playlists => _only('No playlists yet', 'Make one in your library, or import one.', [for (final x in p) items.playlist(x)]),
          _Show.albums => _only('No albums played yet', 'Albums you play show up here.', [for (final x in ref.watch(playedAlbumsProvider).value ?? const <RecentItem>[]) items.recent(x)]),
          _Show.artists => _only('No artists played yet', 'Artists you play show up here.', [for (final x in ref.watch(playedArtistsProvider).value ?? const <RecentItem>[]) items.recent(x)]),
        },
      ],
      );
  }

  List<Widget> _only(String none, String why, List<PcTileData> tiles) => [
    SliverToBoxAdapter(child: SizedBox(height: px(12))),
    if (tiles.isEmpty) SliverToBoxAdapter(child: PcEmpty(none, why)) else PcGrid(tiles),
  ];

  List<Widget> _everything(PcItems items, List<RecentItem> r, List<Mix> m, bool mixesFailed, bool recentFailed, VoidCallback retry) {
    final song = ref.watch(playerSnapshotProvider.select((s) => s.value?.track));
    final unfinished = ref.watch(pcUnfinishedProvider).value ?? const <PcUnfinished>[];
    final today = [for (final x in ref.watch(pcPlaysProvider).value ?? const <PlayEntry>[]) if (dayWords(x.playedAtMs) == 'Today') x];
    final added = ref.watch(pcNewAlbumsProvider).value ?? const <Album>[];
    final pins = ref.watch(homePinsProvider).value ?? const <HomePin>[];
    final week = ref.watch(weekListeningProvider).value;
    final past = ref.watch(onThisDayProvider).value ?? const <OnThisDayItem>[];
    final prefs = ref.watch(homeShelvesProvider);
    final left = song != null
        ? _LeftOff(song)
        : r.isNotEmpty
        ? _Last(items.recent(r.first))
        : null;

    Widget failedShelf(String what) => SliverToBoxAdapter(
      child: PcEmpty('Couldn’t load $what', 'The rest of Home is up to date.', action: 'Try again', onAction: retry),
    );
    Widget inset(Widget w) => SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
        child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: px(760)), child: w)),
      ),
    );

    // The parts you can move and hide. The phone keeps the same order.
    final parts = <String, Widget>{
      if (recentFailed)
        'jump': failedShelf('what you played last')
      else if (r.length > 1)
        'jump': SliverToBoxAdapter(child: _Quick([for (final x in r.skip(song == null ? 1 : 0)) items.recent(x)])),
      if (pins.isNotEmpty) 'pins': SliverToBoxAdapter(child: PcShelf(pinTiles(context, ref, pins))),
      'mood': inset(
        Wrap(spacing: px(8), runSpacing: px(8), children: [for (final mood in MoodKind.values) if (moodLabels[mood] case final name?) PcButton(name, onTap: () => playMoodMix(context, ref, mood))]),
      ),
      if (week != null) 'week': SliverToBoxAdapter(child: Padding(padding: EdgeInsets.symmetric(horizontal: PcSize.gutter), child: _Week(week))),
      if (past.isNotEmpty)
        'onthisday': inset(
          Column(
            children: [
              for (final x in past)
                _Row(
                  cover: (s) => CoverArt(image: imageForSize(context, x.track.artworkUrl, s * 2.7), gradient: coverFor(x.track.artworkUrl, x.track.id), size: s),
                  title: x.track.title,
                  under: x.track.artistDisplay,
                  end: onThisDayLine(x),
                  onTap: () => playCollection(context, ref, tracks: [for (final i in past) i.track], start: x.track, ctx: const PlayContext(contextType: ContextType.other, title: 'On this day')),
                  onMenu: (at) => showSongMenu(context, ref, at, [x.track], onPlay: () => playCollection(context, ref, tracks: [x.track], ctx: const PlayContext(contextType: ContextType.other, title: 'On this day'))),
                ),
            ],
          ),
        ),
      if (mixesFailed) 'made': failedShelf('your mixes') else if (m.isNotEmpty) 'made': SliverToBoxAdapter(child: PcShelf([for (final x in m) items.mix(x)])),
    };
    SliverToBoxAdapter shelf(String name, _Show all, List<PcTileData> tiles) => SliverToBoxAdapter(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PcSection(name, trailing: PcButton('Show all', quiet: true, onTap: () => setState(() => _show = all))),
          PcShelf(tiles),
        ],
      ),
    );
    final lists = ref.watch(playedOrderProvider).playlists(ref.watch(playlistsProvider).value ?? const <Playlist>[]);
    final artists = ref.watch(playedArtistsProvider).value ?? const <RecentItem>[];
    final albums = ref.watch(playedAlbumsProvider).value ?? const <RecentItem>[];
    final shown = [for (final x in prefs) if (!x.hidden && parts.containsKey(x.id)) x.id];

    return [
      const SliverToBoxAdapter(child: _Update()),
      if (left != null)
        SliverToBoxAdapter(
          child: Padding(padding: EdgeInsets.fromLTRB(PcSize.gutter, px(16), PcSize.gutter, 0), child: left),
        ),
      for (final id in shown) ...[
        SliverToBoxAdapter(child: _ShelfName(homeShelfTitles[id]!, onMenu: (at) => _shelfMenu(at, id, shown))),
        parts[id]!,
      ],
      if (unfinished.isNotEmpty)
        SliverToBoxAdapter(child: _Pair(first: null, second: ('Not finished', Column(children: [for (final u in unfinished) _Unfinished(u)])))),
      if (lists.length > 1) shelf('Your playlists', _Show.playlists, [for (final x in lists.take(20)) items.playlist(x)]),
      if (artists.length > 1) shelf('Artists you play', _Show.artists, [for (final x in artists.take(20)) items.recent(x)]),
      if (albums.length > 1) shelf('Albums you play', _Show.albums, [for (final x in albums.take(20)) items.recent(x)]),
      if (today.isNotEmpty || added.isNotEmpty)
        SliverToBoxAdapter(
          child: _Pair(
            first: today.isEmpty
                ? null
                : (
                    'Played today',
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final x in today.take(5)) _Played(x),
                        SizedBox(height: px(6)),
                        PcButton('See history', quiet: true, icon: PcIcons.history, onTap: () => pushBrowse<void>(context, const HistoryPage())),
                      ],
                    ),
                  ),
            second: added.isEmpty ? null : ('Added this week', Column(children: [for (final a in added.take(5)) _Row(cover: items.album(a).cover, title: a.title, under: a.artistDisplay, end: a.trackCount == null ? null : songsLabel(a.trackCount!), onTap: () => openAlbum(context, a.id), onMenu: items.album(a).onMenu)])),
          ),
        ),
      if (prefs.any((x) => x.hidden && parts.containsKey(x.id)))
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter - px(10), px(28), PcSize.gutter, 0),
            child: Align(alignment: Alignment.centerLeft, child: PcButton('Show the hidden parts of Home', quiet: true, onTap: ref.read(homeShelvesProvider.notifier).reset)),
          ),
        ),
    ];
  }
}

/// A shelf's name. Right-click it, or use the button that shows under the mouse, to move or hide the shelf.
class _ShelfName extends StatefulWidget {
  const _ShelfName(this.text, {required this.onMenu});
  final String text;
  final ValueChanged<Offset> onMenu;
  @override
  State<_ShelfName> createState() => _ShelfNameState();
}

class _ShelfNameState extends State<_ShelfName> {
  bool _over = false, _focus = false;
  @override
  Widget build(BuildContext context) => MouseRegion(
    onEnter: (_) => setState(() => _over = true),
    onExit: (_) => setState(() => _over = false),
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: (d) => widget.onMenu(d.globalPosition),
      child: Padding(
        padding: EdgeInsets.fromLTRB(PcSize.gutter, px(32), PcSize.gutter, px(8)),
        child: Row(
          children: [
            Flexible(child: Semantics(header: true, child: Text(widget.text, style: PcType.section))),
            SizedBox(width: px(4)),
            Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onFocusChange: (f) => setState(() => _focus = f),
              child: Opacity(
                opacity: _over || _focus ? 1 : 0,
                child: Builder(
                  builder: (c) => PcIcon(SereneIcons.moreHorizontal, name: 'Move or hide ${widget.text}', size: 28, onTap: () {
                    final box = c.findRenderObject()! as RenderBox;
                    widget.onMenu(box.localToGlobal(Offset(0, box.size.height + px(4))));
                  }),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// How long you listened in the last seven days, a bar for each.
class _Week extends StatelessWidget {
  const _Week(this.w);
  final WeekListening w;
  @override
  Widget build(BuildContext context) {
    final most = w.days.fold(1, (a, b) => a > b ? a : b);
    final now = DateTime.now().weekday;
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return PcTap(
      onTap: () => pushBrowse<void>(context, const StatsPage()),
      label: 'This week, ${w.total}. Open your stats',
      radius: PcRadius.panel,
      color: PcColors.card,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: px(24), vertical: px(20)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(w.total, style: PcType.hero),
                  SizedBox(height: px(2)),
                  Text(w.split.isEmpty ? 'listened this week' : w.split, style: PcType.meta),
                ],
              ),
            ),
            for (final (i, min) in w.days.indexed)
              SizedBox(
                width: px(48),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    SizedBox(
                      height: px(72),
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: px(18),
                          height: px(6 + 66 * min / most),
                          decoration: BoxDecoration(color: i == w.days.length - 1 ? SereneColors.on : Skin.or(PcTheme.worn.tone(0.32, 0.6), (s) => s.dim), borderRadius: BorderRadius.circular(px(9))),
                        ),
                      ),
                    ),
                    SizedBox(height: px(6)),
                    Text(names[(now - w.days.length + i) % 7], style: PcType.meta),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Two lists side by side, or one above the other when the page is narrow.
class _Pair extends StatelessWidget {
  const _Pair({required this.first, required this.second});
  final (String, Widget)? first, second;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= px(780);
      Widget part((String, Widget) p) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PcSection(p.$1, inset: false),
          p.$2,
        ],
      );
      final both = [?first, ?second];
      return Padding(
        padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
        child: !wide || both.length == 1
            ? Align(
                alignment: Alignment.centerLeft,
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final p in both) part(p)]),
              )
            : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 11, child: part(both[0])), SizedBox(width: px(40)), Expanded(flex: 10, child: part(both[1]))]),
      );
    },
  );
}

/// The song that is on, or was when Serene was closed.
class _LeftOff extends ConsumerWidget {
  const _LeftOff(this.t);
  final Track t;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final q = ref.watch(queueViewProvider).value;
    final from = ref.watch(playingContextProvider)?.title;
    final playing = ref.watch(isPlayingProvider);
    final all = q?.state.items.length ?? 0;
    // The queue view stops at 100 songs, so past that the time left is not known.
    final whole = q != null && all - q.state.index - 1 == q.upcoming.length;
    final minutes = !whole ? 0 : q.upcoming.fold<int>(t.durationMs ?? 0, (n, e) => n + (e.track.durationMs ?? 0)) ~/ 60000;
    final where = all > 1 ? 'Song ${q!.state.index + 1} of $all${minutes > 0 ? ', ${formatLength(minutes * 60000)} left' : ''}' : t.artistDisplay;
    return _Big(
      cover: (s) => CoverArt(image: imageForSize(context, t.artworkUrl, s * 2.7), gradient: coverFor(t.artworkUrl, t.albumId ?? t.id), size: s),
      title: (from?.isNotEmpty ?? false) ? from! : t.title,
      under: (from?.isNotEmpty ?? false) ? '${t.title}, ${t.artistDisplay}' : t.albumTitle ?? '',
      where: where,
      buttons: [
        PcButton(playing ? 'Pause' : 'Carry on', icon: playing ? SereneIcons.pause : SereneIcons.play, strong: true, onTap: () => ref.read(playingBackendProvider).playPause()),
        if (all > 1) PcButton('Start again', icon: PcIcons.again, onTap: () => ref.read(serenePlayerProvider).skipTo(0)),
      ],
    );
  }
}

/// Nothing is queued: what was played last.
class _Last extends StatelessWidget {
  const _Last(this.d);
  final PcTileData d;
  @override
  Widget build(BuildContext context) => _Big(
    cover: d.cover,
    title: d.title,
    under: d.subtitle,
    where: '',
    buttons: [
      if (d.onPlay != null) PcButton('Play', icon: SereneIcons.play, strong: true, onTap: d.onPlay),
      PcButton('Open', onTap: d.onOpen),
    ],
  );
}

class _Big extends StatelessWidget {
  const _Big({required this.cover, required this.title, required this.under, required this.where, required this.buttons});
  final Widget Function(double) cover;
  final String title, under, where;
  final List<Widget> buttons;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final wide = box.maxWidth >= px(720);
      return ClipRRect(
        borderRadius: PcRadius.panel,
        child: Stack(
          children: [
            const Positioned.fill(child: PcScene()),
            Container(
              constraints: BoxConstraints(minHeight: pxBig(wide ? 240 : 184)),
              padding: EdgeInsets.all(px(wide ? 36 : 20)),
              child: Row(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: SereneColors.shadow45, offset: Offset(0, px(8)), blurRadius: px(28))]),
                    child: cover(pxBig(wide ? 120 : 88)),
                  ),
                  SizedBox(width: px(wide ? 32 : 20)),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('Where you left off', style: PcType.rowStrong.copyWith(color: SereneColors.on)),
                        SizedBox(height: px(4)),
                        PcBigName(title, most: wide ? 46 : 36),
                        SizedBox(height: px(8)),
                        Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row),
                        if (where.isNotEmpty) ...[SizedBox(height: px(3)), Text(where, style: PcType.meta.copyWith(color: SereneColors.ink80))],
                        SizedBox(height: px(20)),
                        Wrap(spacing: px(8), runSpacing: px(8), children: buttons),
                      ],
                    ),
                  ),
                  if (wide) SizedBox(width: box.maxWidth * 0.18),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _Unfinished extends ConsumerWidget {
  const _Unfinished(this.u);
  final PcUnfinished u;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final a = u.page.album;
    final d = PcItems(context, ref).album(a);
    return _Row(
      cover: d.cover,
      title: a.title,
      under: a.artistDisplay,
      end: 'Song ${u.next + 1} of ${u.page.tracks.length}',
      onTap: d.onOpen,
      onMenu: d.onMenu,
      onPlay: () => ref
          .read(browseDataProvider)
          .playTracks([for (final t in u.page.tracks) t.id], u.next, PlayContext(contextType: ContextType.album, contextId: a.id, title: a.title), false)
          .catchError((Object _) {
            if (context.mounted) showSereneMessage(context, "Couldn't play ${a.title}.");
          }),
    );
  }
}

/// A cover, two lines, and something at the right.
class _Row extends StatelessWidget {
  const _Row({required this.cover, required this.title, required this.under, this.end, required this.onTap, this.onPlay, this.onMenu});
  final Widget Function(double) cover;
  final String title, under;
  final String? end;
  final VoidCallback onTap;
  final VoidCallback? onPlay;
  final ValueChanged<Offset>? onMenu;
  @override
  Widget build(BuildContext context) => PcTap(
    onTap: onTap,
    onMenu: onMenu,
    builder: (context, active, _) => Container(
      height: px(56),
      padding: EdgeInsets.symmetric(horizontal: px(8)),
      child: Row(
        children: [
          cover(px(40)),
          SizedBox(width: px(12)),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row),
                Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
              ],
            ),
          ),
          if (active && onPlay != null)
            ExcludeFocus(child: PcIcon(SereneIcons.play, name: 'Carry on with $title', onTap: onPlay, color: SereneColors.ink))
          else if (end != null)
            Text(end!, style: PcType.meta),
        ],
      ),
    ),
    child: const SizedBox.shrink(),
  );
}

class _Played extends StatelessWidget {
  const _Played(this.p);
  final PlayEntry p;
  @override
  Widget build(BuildContext context) => SizedBox(
    height: px(32),
    child: Row(
      children: [
        SizedBox(width: px(56), child: Text(clockWords(p.playedAtMs), style: PcType.meta.tabular)),
        Expanded(flex: 5, child: Text(p.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.cell)),
        SizedBox(width: px(12)),
        Expanded(flex: 4, child: Text(p.subtitle ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta)),
      ],
    ),
  );
}

class _Update extends ConsumerWidget {
  const _Update();
  @override
  Widget build(BuildContext context, WidgetRef ref) => ref.watch(updateCardProvider) == null
      ? const SizedBox.shrink()
      : Padding(
          padding: EdgeInsets.fromLTRB(PcSize.gutter, px(24), PcSize.gutter, 0),
          child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: BoxConstraints(maxWidth: px(520)), child: const UpdateCard())),
        );
}

/// An empty library: the three ways to get music in.
class _Start extends StatelessWidget {
  const _Start();
  @override
  Widget build(BuildContext context) {
    Widget way(SereneIconData icon, String title, String text, Widget page) => PcTap(
      onTap: () => pushBrowse<void>(context, page),
      radius: BorderRadius.zero,
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: px(16), vertical: px(12)),
        child: Row(
          children: [
            SereneIcon(icon, size: px(18), color: SereneColors.ink),
            SizedBox(width: px(16)),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [Text(title, style: PcType.row), SizedBox(height: px(2)), Text(text, style: PcType.meta)],
              ),
            ),
            SereneIcon(SereneIcons.chevronRight, size: px(15), color: PcColors.quiet),
          ],
        ),
      ),
    );
    return PcPage(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, px(16), PcSize.gutter, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: px(560)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Semantics(header: true, child: Text('Where is your music?', style: PcType.page)),
                    SizedBox(height: px(6)),
                    Text('Pick one to start. You can add the others later.', style: PcType.row.copyWith(color: PcColors.quiet)),
                    SizedBox(height: px(20)),
                    PcGroup(
                      children: [
                        way(SereneIcons.folder, 'Choose a folder', 'Play the music files on this PC', const MusicFoldersPage()),
                        way(PcIcons.sources, 'Add a source', 'Connect a server or a service', const SourcesPage()),
                        way(SereneIcons.importTray, 'Import a playlist', 'Paste a link or open a file', const ImportPlaylistPage()),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// What you played last, as small wide cards that fill the row.
class _Quick extends StatelessWidget {
  const _Quick(this.items);
  final List<PcTileData> items;
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
    child: LayoutBuilder(
      builder: (context, box) {
        final across = (box.maxWidth / px(270)).floor().clamp(2, 4);
        // Whole rows only, so no gap is left at the end.
        final rows = (items.length / across).floor().clamp(1, 2);
        final shown = items.take(rows * across).toList();
        final gap = px(10);
        final width = (box.maxWidth - gap * (across - 1)) / across;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final d in shown)
              SizedBox(
                width: width - 0.01,
                child: PcTap(
                  onTap: d.onOpen,
                  onMenu: d.onMenu,
                  color: PcColors.panel,
                  radius: BorderRadius.circular(px(34)),
                  builder: (context, active, _) => SizedBox(
                    height: px(68),
                    child: Row(
                      children: [
                        SizedBox(width: px(8)),
                        d.cover(px(52)),
                        SizedBox(width: px(14)),
                        Expanded(child: Text(d.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: PcType.rowStrong.copyWith(color: d.playing ? SereneColors.on : null))),
                        SizedBox(width: px(8)),
                        if (active && d.onPlay != null) ...[ExcludeFocus(child: PcPlay(name: 'Play ${d.title}', size: 40, shadow: true, onTap: d.onPlay)), SizedBox(width: px(12))],
                      ],
                    ),
                  ),
                  child: const SizedBox.shrink(),
                ),
              ),
          ],
        );
      },
    ),
  );
}
