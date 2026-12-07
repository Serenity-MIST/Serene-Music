/// Home (board 05): greeting with the blossom, filter chips, Daily Mix capsules,
/// Recently played circles and the week's listening online; "Ready offline" and
/// "Needs a connection" with an offline pill when there is no network.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../data.dart';
import '../helpers.dart';
import '../nav.dart';
import '../providers.dart';
import '../widgets.dart';
import 'home/home_widgets.dart';

const _homeChips = ['All', 'Mixes', 'Playlists', 'Albums', 'Artists'];

class HomePage extends ConsumerWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final offline = ref.watch(isOfflineProvider);
    final greeting = greetingFor(ref.watch(homeClockProvider)());
    return PageFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: SereneSpace.screenTop),
          // Logo 84 px with margin-left -8, then the greeting 16 px after it.
          PageHeader(
            title: greeting,
            leading: SereneLogo(size: dp(84)),
            padding: EdgeInsets.fromLTRB(SereneSpace.gutter - dp(8), 0, SereneSpace.gutter, 0),
          ),
          Expanded(child: offline ? const _OfflineHome() : const _OnlineHome()),
        ],
      ),
    );
  }
}

void _refresh(WidgetRef ref) {
  ref.invalidate(recentProvider);
  ref.invalidate(homeMixesProvider);
  ref.invalidate(playlistsProvider);
  ref.invalidate(offlineReadyPlaylistsProvider);
  ref.invalidate(downloadedIdsProvider);
  ref.invalidate(downloadCountsProvider);
  ref.invalidate(weekListeningProvider);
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
class _CircleGrid extends StatelessWidget {
  const _CircleGrid({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
        child: Wrap(spacing: dp(40), runSpacing: dp(30), children: children),
      );
}

class _OnlineHome extends ConsumerStatefulWidget {
  const _OnlineHome();
  @override
  ConsumerState<_OnlineHome> createState() => _OnlineHomeState();
}

class _OnlineHomeState extends ConsumerState<_OnlineHome> {
  int _chip = 0;

  Widget _gap(double px) => SizedBox(height: dp(px));

  Widget _recentCircle(RecentItem r, Map<String, DownloadCount> counts, {double size = 170}) {
    final liked = r.contextType == ContextType.liked;
    return AlbumCard(
      title: r.title,
      image: imageFor(r.artworkUrl),
      gradient: liked ? SereneCovers.liked : coverFor(r.artworkUrl, r.contextId),
      coverSize: dp(size),
      downloaded: _isDone(counts, liked ? likedCountKey : r.contextId),
      heroTag: CoverHero.tag(r.contextId),
      coverChild: liked ? SereneIcon(SereneIcons.heartFilled, size: dp(size * 60 / 170), color: SereneColors.ink) : null,
      onTap: () => openContext(context, r.contextType, r.contextId),
    );
  }

  Widget _capsule(Mix m, Map<String, DownloadCount> counts) => HomeCapsule(
        id: m.id,
        title: m.title,
        subtitle: m.subtitle ?? songsLabel(m.tracks.length),
        artworkUrl: m.artworkUrls.firstOrNull,
        downloaded: _isDone(counts, m.id),
        onTap: () => openMix(context, m.id),
      );

  @override
  Widget build(BuildContext context) {
    final recent = ref.watch(recentProvider);
    final mixes = ref.watch(homeMixesProvider);
    final lists = ref.watch(playlistsProvider);
    final counts = _ok(ref.watch(downloadCountsProvider)) ?? const <String, DownloadCount>{};
    final week = _ok(ref.watch(weekListeningProvider));

    // The first load shows one skeleton; after that each part fills in alone.
    if (!recent.hasValue && !recent.hasError && !mixes.hasValue && !mixes.hasError && !lists.hasValue && !lists.hasError) {
      return const LoadingSkeleton();
    }
    if (recent.hasError && mixes.hasError && lists.hasError) {
      return ErrorState(
        title: "Couldn't load Home",
        message: 'Something went wrong talking to the core. Try again in a moment.',
        onRetry: () => _refresh(ref),
      );
    }
    final recentItems = recent.value ?? const <RecentItem>[];
    final mixList = mixes.value ?? const <Mix>[];
    final playlistList = lists.value ?? const <Playlist>[];
    if (recentItems.isEmpty && mixList.isEmpty && playlistList.isEmpty) {
      return EmptyState(
        title: 'Nothing here yet',
        message: 'Play something and your mixes and history will show up here.',
        primaryLabel: 'Refresh',
        primaryIcon: SereneIcons.refresh,
        onPrimary: () => _refresh(ref),
      );
    }

    // Daily mixes first, the other mixes after them.
    final orderedMixes = [
      for (final m in mixList) if (m.kind == MixKind.daily) m,
      for (final m in mixList) if (m.kind != MixKind.daily) m,
    ];

    final body = <Widget>[];
    switch (_chip) {
      case 0:
        if (orderedMixes.isNotEmpty) {
          body.addAll([
            _gap(36),
            const SectionHeader(title: 'Made for you'),
            _gap(20),
            HStrip(height: SereneSpace.capsuleH, gap: dp(30), children: [for (final m in orderedMixes) _capsule(m, counts)]),
          ]);
        }
        if (recentItems.isNotEmpty) {
          body.addAll([
            _gap(36),
            const SectionHeader(title: 'Recently played'),
            _gap(18),
            HStrip(height: dp(218.4), gap: dp(40), children: [for (final r in recentItems) _recentCircle(r, counts)]),
          ]);
        }
        if (week != null) {
          body.addAll([
            _gap(36),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
              child: StatPill(
                label: 'This week',
                value: week.total,
                caption: week.split.isNotEmpty ? week.split : 'On this phone',
                trailing: HomeWeekBars(minutes: week.days),
              ),
            ),
          ]);
        }
      case 1:
        body.add(_gap(36));
        body.add(const SectionHeader(title: 'Mixes'));
        body.add(_gap(20));
        body.add(orderedMixes.isEmpty
            ? const _NothingHere('No mixes yet. They build up as you listen.')
            : Padding(
                padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                child: Wrap(spacing: dp(30), runSpacing: dp(30), children: [for (final m in orderedMixes) _capsule(m, counts)]),
              ));
      case 2:
        body.add(_gap(36));
        body.add(const SectionHeader(title: 'Your playlists'));
        body.add(_gap(18));
        body.add(playlistList.isEmpty
            ? const _NothingHere('No playlists yet.')
            : _CircleGrid(children: [
                for (final p in playlistList)
                  AlbumCard(
                    title: p.name,
                    image: imageFor(p.coverUrl),
                    gradient: coverFor(p.coverUrl, p.id),
                    downloaded: _isDone(counts, p.id),
                    heroTag: CoverHero.tag(p.id),
                    onTap: () => openPlaylist(context, p.id),
                  ),
              ]));
      case 3:
      case 4:
        final type = _chip == 3 ? ContextType.album : ContextType.artist;
        final items = [for (final r in recentItems) if (r.contextType == type) r];
        body.add(_gap(36));
        body.add(SectionHeader(title: _chip == 3 ? 'Albums' : 'Artists'));
        body.add(_gap(18));
        body.add(items.isEmpty
            ? _NothingHere(_chip == 3 ? 'No albums played yet.' : 'No artists played yet.')
            : _CircleGrid(children: [for (final r in items) _recentCircle(r, counts)]));
    }

    return RefreshIndicator(
      color: SereneColors.amber,
      backgroundColor: SereneColors.surface,
      onRefresh: () async => _refresh(ref),
      child: ListView(
        padding: EdgeInsets.only(bottom: dp(40)),
        children: [
          _gap(28),
          ChipRow(labels: _homeChips, selected: _chip, onSelected: (i) => setState(() => _chip = i)),
          ...body,
        ],
      ),
    );
  }
}

class _OfflineHome extends ConsumerWidget {
  const _OfflineHome();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lists = ref.watch(playlistsProvider);
    return AsyncView<List<Playlist>>(
      value: lists,
      onRetry: () => _refresh(ref),
      errorTitle: "Couldn't load your playlists",
      builder: (all) {
        final mixList = ref.watch(homeMixesProvider).value ?? const <Mix>[];
        final recentItems = ref.watch(recentProvider).value ?? const <RecentItem>[];
        final counts = _ok(ref.watch(downloadCountsProvider)) ?? const <String, DownloadCount>{};
        final readyIds = ref.watch(offlineReadyPlaylistsProvider).value ?? const <String>{};
        return _offlineBody(context, ref, all, mixList, recentItems, counts, readyIds);
      },
    );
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
        onTap: () => openContext(context, r.contextType, r.contextId),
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
    return ListView(
      padding: EdgeInsets.only(bottom: dp(40)),
      children: [
        gap(24),
        const Padding(padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: OfflinePill(label: "Offline · showing what's on this phone")),
        if (items == 0)
          const Padding(
            padding: EdgeInsets.only(top: 40),
            child: EmptyState(
              title: 'Nothing on this phone yet',
              message: 'Download playlists and albums while you are online and they will play here.',
            ),
          )
        else ...[
          gap(36),
          SectionHeader(title: 'Ready offline', trailingText: '$items ${items == 1 ? 'item' : 'items'}'),
          if (readyMixes.isNotEmpty) ...[
            gap(20),
            HStrip(height: SereneSpace.capsuleH, gap: dp(30), children: [
              for (final m in readyMixes)
                HomeCapsule(
                  id: m.id,
                  title: m.title,
                  subtitle: m.subtitle ?? songsLabel(m.tracks.length),
                  artworkUrl: m.artworkUrls.firstOrNull,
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
          gap(36),
          const SectionHeader(title: 'Needs a connection', dim: true),
          gap(18),
          HStrip(height: dp(178.4), gap: dp(40), children: needs),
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
