/// Home: what you played last, your mixes, your playlists, and the albums and
/// artists you come back to.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../../mobile/browse/async_view.dart';
import '../../mobile/browse/nav.dart';
import '../../mobile/browse/providers.dart';
import '../../mobile/extras/import/import_page.dart';
import '../../mobile/you/music_folders.dart';
import '../../mobile/you/sources_page.dart';
import '../../mobile/you/stats_page.dart';
import '../../mobile/you/update_card.dart';
import '../pc_items.dart';
import '../pc_kit.dart';
import '../pc_tiles.dart';
import 'pc_page.dart';

class PcHome extends ConsumerWidget {
  const PcHome({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentProvider);
    final mixes = ref.watch(homeMixesProvider);
    final lists = ref.watch(playlistsProvider);
    final albums = ref.watch(playedAlbumsProvider).value ?? const <RecentItem>[];
    final artists = ref.watch(playedArtistsProvider).value ?? const <RecentItem>[];
    final week = ref.watch(weekListeningProvider).value;
    final items = PcItems(context, ref);

    final waiting = !recent.hasValue && !recent.hasError || !mixes.hasValue && !mixes.hasError || !lists.hasValue && !lists.hasError;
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

    Widget failedShelf(String what) => SliverToBoxAdapter(
      child: PcEmpty('Couldn’t load $what', 'The rest of Home is up to date.', action: 'Try again', onAction: retry),
    );

    return PcPage(
      slivers: [
        SliverToBoxAdapter(
          child: PcTitle(
            'Home',
            trailing: [
              if (week != null)
                PcTap(
                  onTap: () => pushBrowse<void>(context, const StatsPage()),
                  tooltip: 'Open your stats',
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: px(12), vertical: px(7)),
                    child: Text('${week.total} this week', style: PcType.row.copyWith(color: SereneColors.ink2)),
                  ),
                ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: _Update()),
        if (recent.hasError) failedShelf('what you played last') else if (r.isNotEmpty) PcQuick([for (final x in r.take(8)) items.recent(x)]),
        if (mixes.hasError)
          failedShelf('your mixes')
        else if (m.isNotEmpty) ...[
          const SliverToBoxAdapter(child: PcSection('Made for you')),
          PcGrid([for (final x in m) items.mix(x)], rows: 1),
        ],
        if (lists.hasError)
          failedShelf('your playlists')
        else if (p.isNotEmpty) ...[
          const SliverToBoxAdapter(child: PcSection('Your playlists')),
          PcGrid([for (final x in p) items.playlist(x)], rows: 1),
        ],
        if (albums.isNotEmpty) ...[
          const SliverToBoxAdapter(child: PcSection('Albums you play')),
          PcGrid([for (final x in albums) items.recent(x)], rows: 1),
        ],
        if (artists.isNotEmpty) ...[
          const SliverToBoxAdapter(child: PcSection('Artists you play')),
          PcGrid([for (final x in artists) items.recent(x)], rows: 1),
        ],
      ],
    );
  }
}

class _Update extends StatelessWidget {
  const _Update();
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
    child: Align(
      alignment: Alignment.centerLeft,
      child: ConstrainedBox(constraints: BoxConstraints(maxWidth: px(520)), child: const UpdateCard()),
    ),
  );
}

/// An empty library: the three ways to get music in.
class _Start extends StatelessWidget {
  const _Start();
  @override
  Widget build(BuildContext context) {
    Widget way(SereneIconData icon, String title, String text, Widget page) => Padding(
      padding: EdgeInsets.only(bottom: px(8)),
      child: PcTap(
        onTap: () => pushBrowse<void>(context, page),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: px(20), vertical: px(12)),
          child: Row(
            children: [
              SereneIcon(icon, size: px(20), color: SereneColors.ink),
              SizedBox(width: px(18)),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [Text(title, style: PcType.rowStrong), SizedBox(height: px(2)), Text(text, style: PcType.meta)],
                ),
              ),
              SereneIcon(SereneIcons.chevronRight, size: px(16), color: SereneColors.ink2),
            ],
          ),
        ),
      ),
    );
    return PcPage(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, px(24), PcSize.gutter, px(24)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SereneLogo(size: px(72), semanticLabel: null),
                SizedBox(height: px(20)),
                Text('Where is your music?', style: PcType.page),
                SizedBox(height: px(8)),
                Text('Pick one to start. You can add the others later.', style: PcType.row.copyWith(color: SereneColors.ink2)),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
              width: px(520),
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(20)),
                child: Column(
                  children: [
                    way(SereneIcons.link, 'Add a source', 'Connect a server or a service', const SourcesPage()),
                    way(SereneIcons.folder, 'Choose a folder', 'Play the music files on this PC', const MusicFoldersPage()),
                    way(SereneIcons.importTray, 'Import a playlist', 'Paste a link or open a file', const ImportPlaylistPage()),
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
