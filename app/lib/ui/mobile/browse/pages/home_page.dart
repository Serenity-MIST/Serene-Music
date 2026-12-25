/// Home (round 2 polish; board 05 was a template). Online: the greeting, chips, then
/// "Jump back in" (recent things, two per row) at the top, the other shelves, and
/// "Made for you" last as a normal row of mix cards. A fresh install gets one starter card. Offline: "Ready offline" and
/// "Needs a connection" with an offline pill, under the same backdrop.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/desktop/device_word.dart';
import '../async_view.dart' show PageLoading;
import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../../moments/backend.dart' show currentMomentProvider, justPlayProvider;
import '../../moments/home_card.dart';
import '../../extras/import/import.dart';
import '../../you/music_folders.dart' show MusicFoldersPage;
import '../../you/sources_page.dart';
import '../../you/stats_page.dart' show StatsPage;
import '../../you/you_common.dart' show pushYou;
import '../actions.dart' show openRecent;
import '../data.dart';
import '../helpers.dart';
import '../nav.dart';
import '../playlist_cover.dart';
import '../providers.dart';
import '../features/home_extras.dart';
import '../features/mood_mix.dart';
import '../features/on_this_day.dart';
import '../features/pins.dart';
import '../widgets.dart';
import 'home/card_colors.dart';
import 'home/home_polish.dart';
import 'home/played_merge.dart';
import 'search/grid.dart';
import 'home/home_shelves.dart';
import 'home/home_widgets.dart';

const _homeChips = ['All', 'Mixes', 'Playlists', 'Albums', 'Artists'];

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    // The backdrop paints the tint, so there is no PageFrame fade here.
    return Material(
      color: SereneColors.ground,
      child: SafeArea(bottom: false, child: SizedBox.expand(child: offline ? const _OfflineHome() : const _OnlineHome())),
    );
  }
}

/// Logo and greeting.
class _Greeting extends ConsumerWidget {
  const _Greeting();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final greeting = greetingFor(ref.watch(homeClockProvider)());
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SizedBox(height: SereneSpace.screenTop),
      // Logo 84 px with margin-left -8, then the greeting 16 px after it.
      PageHeader(
        title: greeting,
        leading: SereneLogo(size: dp(84)),
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter - dp(8), 0, SereneSpace.gutter, 0),
      ),
    ]);
  }
}

/// The backdrop's tint while nothing in view gives one: the playing song's.
Color? _playingTint(WidgetRef ref) => ref.watch(nowPlayingIdProvider) != null ? ref.watch(currentTintProvider) : null;

/// Greeting over the backdrop, then a state (loading, error) below it.
class _HeaderThen extends ConsumerWidget {
  const _HeaderThen(this.below);
  final Widget below;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        HomeBackdrop(tint: _playingTint(ref), child: const _Greeting()),
        Expanded(child: below),
      ]);
}

void _refresh(WidgetRef ref) {
  ref.invalidate(justPlayProvider);
  ref.invalidate(currentMomentProvider);
  ref.invalidate(recentProvider);
  ref.invalidate(playedAlbumsProvider);
  ref.invalidate(playedArtistsProvider);
  ref.invalidate(homeMixesProvider);
  ref.invalidate(playlistsProvider);
  ref.invalidate(offlineReadyPlaylistsProvider);
  ref.invalidate(downloadedIdsProvider);
  ref.invalidate(downloadCountsProvider);
  ref.invalidate(weekListeningProvider);
  ref.invalidate(homeLibraryEmptyProvider);
  ref.invalidate(homePinsProvider);
  ref.invalidate(onThisDayProvider);
}

bool _isDone(Map<String, DownloadCount> counts, String id) => counts[id]?.all ?? false;

/// Dim line for a chip with nothing to show.
class _NothingHere extends StatelessWidget {
  const _NothingHere(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(60), SereneSpace.gutter, 0),
        child: Center(child: Text(text, textAlign: TextAlign.center, style: SereneType.meta.copyWith(color: SereneColors.ink3))),
      );
}

/// Circles that wrap onto rows (filtered views).
class _OnlineHome extends ConsumerStatefulWidget {
  const _OnlineHome();
  @override
  ConsumerState<_OnlineHome> createState() => _OnlineHomeState();
}

class _OnlineHomeState extends ConsumerState<_OnlineHome> {
  int _chip = 0;

  Widget _gap(double px) => SizedBox(height: dp(px));

  /// [covers]: the cover each mix shows (no two the same where another is on offer).
  Widget _capsule(Mix m, Map<String, DownloadCount> counts, Map<String, String?> covers) => HomeCapsule(
        id: m.id,
        title: m.title,
        subtitle: m.subtitle ?? songsLabel(m.tracks.length),
        artworkUrl: covers[m.id] ?? m.artworkUrls.firstOrNull,
        downloaded: _isDone(counts, m.id),
        onTap: () => openMix(context, m.id),
      );

  bool _isCurrent(PlayContext? now, ContextType type, String id) =>
      now != null && now.contextType == type && (type == ContextType.liked || now.contextId == id);

  List<JumpBackInItem> _jumpItems(List<RecentItem> recent, List<Playlist> lists, PlayContext? now, int? likedCount) {
    if (recent.isNotEmpty) {
      return [
        for (final r in recent)
          JumpBackInItem(
            title: r.title,
            subtitle: jumpSubtitle(r, likedCount),
            image: imageFor(r.artworkUrl),
            cover: imageFor(r.artworkUrl) == null ? paintedCoverFor(r.artworkUrl, r.contextId, liked: r.contextType == ContextType.liked) : null,
            art: r.contextType == ContextType.playlist ? PlaylistCover(id: r.contextId, coverUrl: r.artworkUrl, size: SereneFit.realDp(context, SereneSizes.rowCover), grey: false, shadow: false) : null,
            playing: _isCurrent(now, r.contextType, r.contextId),
            onTap: () => openRecent(context, ref, r),
          ),
      ];
    }
    return [
      for (final p in lists)
        JumpBackInItem(
          title: p.name,
          subtitle: 'Playlist',
          image: imageFor(p.coverUrl),
          cover: imageFor(p.coverUrl) == null ? paintedCoverFor(p.coverUrl, p.id) : null,
          art: PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: SereneFit.realDp(context, SereneSizes.rowCover), grey: false, shadow: false),
          playing: _isCurrent(now, ContextType.playlist, p.id),
          onTap: () => openPlaylist(context, p.id),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final recent = ref.watch(recentProvider);
    final mixes = ref.watch(homeMixesProvider);
    final lists = ref.watch(playlistsProvider);
    final counts = _ok(ref.watch(downloadCountsProvider)) ?? const <String, DownloadCount>{};
    final weekAsync = ref.watch(weekListeningProvider);
    final week = _ok(weekAsync);
    final now = ref.watch(playingContextProvider);
    final audible = ref.watch(isPlayingProvider);

    // The first load shows one skeleton; after that each part fills in alone.
    if (!recent.hasValue && !recent.hasError && !mixes.hasValue && !mixes.hasError && !lists.hasValue && !lists.hasError) {
      return const _HeaderThen(PageLoading());
    }
    // The saved shelf layout is read first (one cheap setting), so the shelves are laid
    // out once, in their final order.
    if (ref.watch(homeShelvesReadyProvider).isLoading) return const _HeaderThen(PageLoading());
    if (recent.hasError && mixes.hasError && lists.hasError) {
      return _HeaderThen(ErrorState(
        title: "Couldn't load Home",
        message: 'Something went wrong talking to the core. Try again in a moment.',
        onRetry: () => _refresh(ref),
      ));
    }
    final recentItems = recent.value ?? const <RecentItem>[];
    final mixList = mixes.value ?? const <Mix>[];
    final playlistList = lists.value ?? const <Playlist>[];
    if (recentItems.isEmpty && mixList.isEmpty && playlistList.isEmpty && !recent.hasError && !mixes.hasError) {
      final empty = ref.watch(homeLibraryEmptyProvider);
      if (!empty.hasValue && !empty.hasError) return const _HeaderThen(PageLoading());
      if (empty.value ?? true) {
        // Fresh install: one calm card, three ways in.
        return RefreshIndicator(
          color: SereneColors.amber,
          backgroundColor: SereneColors.surface,
          onRefresh: () async => _refresh(ref),
          child: ListView(padding: EdgeInsets.only(bottom: dp(40)), children: [
            HomeBackdrop(tint: _playingTint(ref), child: const _Greeting()),
            SizedBox(height: dp(48)),
            HomeStarterCard(
              onAddSource: () => pushYou<void>(context, const SourcesPage()),
              onScanFiles: () => pushYou<void>(context, const MusicFoldersPage()),
              onImport: () => pushBrowse(context, const ImportPlaylistPage()),
            ),
          ]),
        );
      }
      return _HeaderThen(EmptyState(
        title: 'Nothing here yet',
        message: 'Play something and your mixes and history will show up here.',
        primaryLabel: 'Refresh',
        primaryIcon: SereneIcons.refresh,
        onPrimary: () => _refresh(ref),
        topGap: dp(60),
      ));
    }

    // Daily mixes first, the other mixes after them.
    final orderedMixes = [
      for (final m in mixList) if (m.kind == MixKind.daily) m,
      for (final m in mixList) if (m.kind != MixKind.daily) m,
    ];

    final mixCovers = chooseMixCovers(orderedMixes);

    // Backdrop: the playing song's colours.
    final tint = _playingTint(ref);

    final body = <Widget>[];
    switch (_chip) {
      case 0:
        final jump = _jumpItems(recentItems, playlistList, now, _ok(ref.watch(likedCountProvider)));
        // Each shelf is one list item: its content, or a calm "Couldn't load" pill in
        // the same place when its data failed. Hidden shelves are left out.
        final shelves = <String, (String, Widget)>{};
        final pinsAsync = ref.watch(homePinsProvider);
        if (pinsAsync.hasError && !pinsAsync.hasValue) {
          shelves['pins'] = ('Pinned', ShelfFailedPill(onRetry: () => ref.invalidate(homePinsProvider)));
        } else if (pinsAsync.hasValue && pinsAsync.requireValue.isNotEmpty) {
          shelves['pins'] = ('Pinned', PinsShelf(pins: pinsAsync.requireValue));
        }
        shelves['mood'] = ('Mood mixes', const MoodShelf());
        final dayAsync = ref.watch(onThisDayProvider);
        if (dayAsync.hasError && !dayAsync.hasValue) {
          shelves['onthisday'] = ('On this day', ShelfFailedPill(onRetry: () => ref.invalidate(onThisDayProvider)));
        } else if (dayAsync.hasValue && dayAsync.requireValue.isNotEmpty) {
          shelves['onthisday'] = ('On this day', OnThisDayShelf(items: dayAsync.requireValue));
        }
        if (recent.hasError && !recent.hasValue) {
          shelves['jump'] = ('Jump back in', ShelfFailedPill(onRetry: () => ref.invalidate(recentProvider)));
        } else if (jump.isNotEmpty) {
          shelves['jump'] = (
            recentItems.isNotEmpty ? 'Jump back in' : 'Your playlists',
            HomeJumpList(items: jump, maxItems: 6, animateIndicator: audible),
          );
        }
        // Made for you: a normal row of mix cards, like the other shelves (last by default).
        if (mixes.hasError && !mixes.hasValue) {
          shelves['made'] = ('Made for you', ShelfFailedPill(onRetry: () => ref.invalidate(homeMixesProvider)));
        } else if (orderedMixes.isNotEmpty) {
          shelves['made'] = ('Made for you', HStrip(height: SereneSpace.capsuleH, gap: dp(30), children: [for (final m in orderedMixes) _capsule(m, counts, mixCovers)]));
        }
        if (weekAsync.hasError && !weekAsync.hasValue) {
          shelves['week'] = ('This week', ShelfFailedPill(onRetry: () => ref.invalidate(weekListeningProvider)));
        } else if (week != null) {
          shelves['week'] = (
            'This week',
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
              child: SerenePressable(
                shape: const RoundedRectangleBorder(borderRadius: SereneRadii.pill),
                semanticLabel: 'This week, ${week.total}, open stats',
                onTap: () => pushYou<void>(context, const StatsPage(), inTab: true),
                child: StatPill(
                  label: 'This week',
                  value: week.total,
                  caption: week.split.isNotEmpty ? week.split : null, // all phones are one: no line when only phones listened
                  trailing: HomeWeekBars(minutes: week.days),
                ),
              ),
            ),
          );
        }
        body.add(const HomeKeepAlive(key: ValueKey('home-moments'), child: HomeMoments()));
        final prefs = ref.watch(homeShelvesProvider);
        final shown = [for (final p in prefs) if (!p.hidden && shelves.containsKey(p.id)) p.id];
        var n = 0;
        for (final id in shown) {
          final (title, content) = shelves[id]!;
          final isWeek = id == 'week' && content is! ShelfFailedPill;
          // The week pill carries its own title, so the long-press goes on the pill.
          void menu() => _shelfMenu(id, title, shown);
          body.add(HomeKeepAlive(
            key: ValueKey('shelf-$id'),
            child: SereneRise(
              delay: SereneStagger.delayFor(3 + n++),
              child: Padding(
                padding: EdgeInsets.only(top: isWeek ? SereneSizes.gapSectionTop : 0),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (!isWeek) ...[
                    GestureDetector(behavior: HitTestBehavior.opaque, onLongPress: menu, child: SectionHeader(title: title)),
                    SizedBox(height: SereneSizes.gapSectionBottom),
                  ],
                  isWeek ? GestureDetector(behavior: HitTestBehavior.opaque, onLongPress: menu, child: content) : content,
                ]),
              ),
            ),
          ));
        }
        if (prefs.any((p) => p.hidden && shelves.containsKey(p.id))) {
          body.add(Padding(
            padding: EdgeInsets.only(top: dp(40)),
            child: HomeQuietPill(label: 'Some shelves are hidden · Show all', onTap: () => ref.read(homeShelvesProvider.notifier).showAll()),
          ));
        }
      case 1:
        body.add(const SectionHeader(title: 'Mixes'));
        body.add(_gap(20));
        if (orderedMixes.isEmpty) {
          body.add(const _NothingHere('No mixes yet. They build up as you listen.'));
        } else {
          // The same even two-column grid as Search: filling the width, 16 dp sides and gaps.
          body.addAll(evenGridRows([
            for (final m in orderedMixes)
              HomeMixCard(
                id: m.id,
                title: m.title,
                subtitle: m.subtitle ?? songsLabel(m.tracks.length),
                artworkUrl: mixCovers[m.id] ?? m.artworkUrls.firstOrNull,
                downloaded: _isDone(counts, m.id),
                onTap: () => openMix(context, m.id),
              ),
          ], keyPrefix: 'home-mix-row'));
        }
      case 2:
        body.add(const SectionHeader(title: 'Your playlists'));
        body.add(_gap(18));
        if (playlistList.isEmpty) {
          body.add(const _NothingHere('No playlists yet.'));
        } else {
          // The same even grid; one entry per playlist id.
          final seenLists = <String>{};
          body.addAll(searchGridRows([
            for (final p in playlistList)
              if (seenLists.add(p.id))
                SearchGridItem(
                  title: p.name,
                  subtitle: songsLabel(p.trackCount),
                  round: true,
                  downloaded: _isDone(counts, p.id),
                  heroTag: CoverHero.tag(p.id),
                  keyValue: 'home-playlist-${p.id}',
                  artBuilder: (size) => PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: size, grey: false),
                  onTap: () => openPlaylist(context, p.id),
                ),
          ]));
        }
      case 3:
      case 4:
        final type = _chip == 3 ? ContextType.album : ContextType.artist;
        // Played albums / artists: recent plus the most played, not just the 12 newest of everything.
        final played = ref.watch(_chip == 3 ? playedAlbumsProvider : playedArtistsProvider).value;
        final items = played ?? mergePlayed([for (final r in recentItems) if (r.contextType == type) r]);
        body.add(SectionHeader(title: _chip == 3 ? 'Albums' : 'Artists'));
        body.add(_gap(18));
        if (items.isEmpty) {
          body.add(_NothingHere(_chip == 3 ? 'No albums played yet.' : 'No artists played yet.'));
        } else {
          // The same even two-column grid as Search: filling the width, 16 dp sides and gaps; albums
          // are rounded squares, artists round.
          body.addAll(searchGridRows([
            for (final r in items)
              SearchGridItem(
                title: r.title,
                subtitle: _chip == 3 ? (r.subtitle ?? 'Album') : 'Artist',
                image: imageFor(r.artworkUrl),
                round: _chip == 4,
                downloaded: _isDone(counts, r.contextId),
                heroTag: CoverHero.tag(r.contextId),
                keyValue: 'home-played-${r.contextType.name}-${r.contextId}',
                onTap: () => openRecent(context, ref, r),
              ),
          ]));
        }
    }

    return RefreshIndicator(
      color: SereneColors.amber,
      backgroundColor: SereneColors.surface,
      onRefresh: () async => _refresh(ref),
      child: ListView(
        padding: EdgeInsets.only(bottom: dp(40)),
        children: [
          HomeKeepAlive(key: const ValueKey('home-top'), child: HomeBackdrop(
            tint: tint,
            child: SereneStagger(children: [
              const _Greeting(),
              _gap(28),
              ChipRow(labels: _homeChips, selected: _chip, onSelected: (i) => setState(() => _chip = i)),
            ]),
          )),
          const PinsWidgetSyncer(), // zero size: tells the pins widget once
          ...body,
        ],
      ),
    );
  }

  /// Long-press on a shelf title: Hide, Move up, Move down, Reset Home layout.
  Future<void> _shelfMenu(String id, String title, List<String> shown) async {
    final i = shown.indexOf(id);
    final choice = await showHomeShelfMenu(context, title: title, canMoveUp: i > 0, canMoveDown: i >= 0 && i < shown.length - 1);
    if (choice == null || !mounted) return;
    final n = ref.read(homeShelvesProvider.notifier);
    switch (choice) {
      case HomeShelfChoice.hide:
        n.hide(id);
      case HomeShelfChoice.up:
        n.move(id, -1, shown);
      case HomeShelfChoice.down:
        n.move(id, 1, shown);
      case HomeShelfChoice.reset:
        n.reset();
    }
  }
}


class _OfflineHome extends ConsumerWidget {
  const _OfflineHome();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(playlistsProvider);
    if (!lists.hasValue) {
      return _HeaderThen(lists.hasError
          ? ErrorState(
              title: "Couldn't load your playlists",
              message: 'Something went wrong talking to the core. Try again in a moment.',
              onRetry: () => _refresh(ref),
            )
          : const PageLoading());
    }
    final mixList = ref.watch(homeMixesProvider).value ?? const <Mix>[];
    final recentItems = ref.watch(recentProvider).value ?? const <RecentItem>[];
    final counts = _ok(ref.watch(downloadCountsProvider)) ?? const <String, DownloadCount>{};
    final readyIds = ref.watch(offlineReadyPlaylistsProvider).value ?? const <String>{};
    return _offlineBody(context, ref, lists.requireValue, mixList, recentItems, counts, readyIds);
  }

  Widget _offlineBody(
    BuildContext context,
    WidgetRef ref,
    List<Playlist> all,
    List<Mix> mixList,
    List<RecentItem> recentItems,
    Map<String, DownloadCount> counts,
    Set<String> readyIds,
  ) {
    Widget gap(double px) => SizedBox(height: dp(px));
    bool onPhone(String id) => (counts[id]?.any ?? false) || readyIds.contains(id);

    final readyMixes = [for (final m in mixList) if (_isDone(counts, m.id)) m];
    final readyCovers = chooseMixCovers(readyMixes);

    // Two-up tiles: playlists, then the albums and Liked Songs played lately, with what is on the phone.
    final tiles = <Widget>[];
    final used = <String>{};
    String countLine(String id, int total, String kind) {
      final c = counts[id];
      if (c == null || c.all) return '$kind · ${c?.total ?? total}';
      return '${c.onPhone} of ${c.total}';
    }

    for (final p in all) {
      if (!onPhone(p.id)) continue;
      used.add(p.id);
      tiles.add(HomeTile(
        id: p.id,
        title: p.name,
        subtitle: countLine(p.id, p.trackCount, 'Playlist'),
        artworkUrl: p.coverUrl,
        downloaded: true,
        onTap: () => openPlaylist(context, p.id),
      ));
    }
    var likedShown = false;
    for (final r in recentItems) {
      final liked = r.contextType == ContextType.liked;
      final key = liked ? likedCountKey : r.contextId;
      if (r.contextType == ContextType.artist || r.contextType == ContextType.playlist && used.contains(r.contextId)) continue;
      if (!(counts[key]?.any ?? false)) continue;
      if (!used.add(key)) continue;
      likedShown |= liked;
      tiles.add(HomeTile(
        id: r.contextId,
        title: r.title,
        subtitle: countLine(key, 0, liked ? 'Liked' : 'Album'),
        artworkUrl: r.artworkUrl,
        liked: liked,
        downloaded: true,
        onTap: () => openRecent(context, ref, r),
      ));
    }
    if (!likedShown && (counts[likedCountKey]?.any ?? false)) {
      tiles.add(HomeTile(
        id: 'liked',
        title: 'Liked Songs',
        subtitle: countLine(likedCountKey, 0, 'Liked'),
        artworkUrl: null,
        liked: true,
        downloaded: true,
        onTap: () => openContext(context, ContextType.liked, 'liked'),
      ));
    }

    // Everything else needs the network: dimmed, grey, not tappable.
    final needs = <AlbumCard>[];
    for (final m in mixList) {
      if (_isDone(counts, m.id)) continue;
      needs.add(_dimCircle(m.title, m.artworkUrls.firstOrNull, m.id));
    }
    for (final r in recentItems) {
      if (r.contextType == ContextType.liked || (counts[r.contextId]?.any ?? false)) continue;
      needs.add(_dimCircle(r.title, r.artworkUrl, r.contextId));
    }
    for (final p in all) {
      if (onPhone(p.id)) continue;
      needs.add(_dimCircle(p.name, p.coverUrl, p.id));
    }

    final items = readyMixes.length + tiles.length;
    // Still counting, or it failed: not the same as having nothing.
    final counting = ref.watch(downloadCountsProvider);
    return ListView(
      padding: EdgeInsets.only(bottom: dp(40)),
      children: [
        HomeBackdrop(
          tint: _playingTint(ref),
          child: SereneStagger(children: [
            const _Greeting(),
            gap(24),
            const Padding(padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: OfflinePill(label: "Offline · showing what's on this $deviceWord")),
          ]),
        ),
        if (items == 0 && !counting.hasValue)
          Padding(
            padding: const EdgeInsets.only(top: 40),
            child: counting.hasError
                ? ErrorState(
                    title: "Couldn't look at your downloads",
                    message: 'Try again in a moment.',
                    onRetry: () => ref.invalidate(downloadCountsProvider),
                  )
                : const PageLoading(),
          )
        else if (items == 0)
          const Padding(
            padding: EdgeInsets.only(top: 40),
            child: EmptyState(
              title: 'Nothing on this $deviceWord yet',
              message: 'Download playlists and albums while you are online and they will play here.',
            ),
          )
        else ...[
          SectionHeader(title: 'Ready offline', trailingText: '$items ${items == 1 ? 'item' : 'items'}'),
          if (readyMixes.isNotEmpty) ...[
            gap(20),
            HStrip(height: SereneSpace.capsuleH, gap: dp(30), children: [
              for (final m in readyMixes)
                HomeCapsule(
                  id: m.id,
                  title: m.title,
                  subtitle: m.subtitle ?? songsLabel(m.tracks.length),
                  artworkUrl: readyCovers[m.id] ?? m.artworkUrls.firstOrNull,
                  downloaded: true,
                  onTap: () => openMix(context, m.id),
                ),
            ]),
          ],
          if (tiles.isNotEmpty) ...[
            gap(30),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
              child: _TileGrid(tiles: tiles),
            ),
          ],
        ],
        if (needs.isNotEmpty) ...[
          const SectionHeader(title: 'Needs a connection', dim: true),
          gap(18),
          HStrip(height: dp(215), gap: dp(40), children: needs),
        ],
      ],
    );
  }

  AlbumCard _dimCircle(String title, String? artwork, String id) => AlbumCard(
        title: title,
        image: imageFor(artwork),
        gradient: coverFor(artwork, id),
        coverSize: dp(130),
        unavailable: true,
      );
}

/// 2-up grid of 465 px tiles, 30 px across and 20 px down.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.tiles});
  final List<Widget> tiles;
  @override
  Widget build(BuildContext context) => Column(children: [
        for (var i = 0; i < tiles.length; i += 2) ...[
          if (i > 0) SizedBox(height: dp(20)),
          Row(children: [
            Expanded(child: tiles[i]),
            SizedBox(width: dp(30)),
            Expanded(child: i + 1 < tiles.length ? tiles[i + 1] : const SizedBox.shrink()),
          ]),
        ],
      ]);
}

/// The value, or null while loading or failed (extras never block the page).
T? _ok<T>(AsyncValue<T> v) => v.hasValue ? v.requireValue : null;
