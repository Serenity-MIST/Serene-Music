/// Search: results appear while you type, from this PC first and then from your sources.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../../mobile/browse/actions.dart';
import '../../mobile/browse/data.dart';
import '../../mobile/browse/feature_providers.dart';
import '../../mobile/browse/helpers.dart';
import '../../mobile/browse/pages/search/merge.dart';
import '../../mobile/browse/pages/search/more_results.dart';
import '../../mobile/browse/pages/search/no_source.dart';
import '../../mobile/browse/pages/search/tap_plays.dart';
import '../../mobile/browse/pages/search/versions.dart' show versionLabel;
import '../../mobile/browse/providers.dart';
import '../pc_items.dart';
import '../../../design/desktop/pc_kit.dart';
import '../pc_songs.dart';
import '../pc_tiles.dart';
import 'pc_page.dart';

/// The words in the search box, once typing pauses.
class PcQuery extends Notifier<String> {
  @override
  String build() => '';
  void set(String q) => state = q.trim();
}

final pcQueryProvider = NotifierProvider<PcQuery, String>(PcQuery.new);

/// Asks the search box to take these words (a recent search was clicked).
final pcSearchFill = ValueNotifier<String?>(null);

enum _Show { all, songs, albums, artists, playlists, here }

class PcSearch extends ConsumerStatefulWidget {
  const PcSearch({super.key});
  @override
  ConsumerState<PcSearch> createState() => _PcSearchState();
}

class _PcSearchState extends ConsumerState<PcSearch> {
  _Show _show = _Show.all;
  String _for = '';

  // What was found so far for these words: rows never move, new ones go at the end.
  TrackList _songs = newTrackList();
  final _albums = <String, Album>{};
  final _artists = <String, Artist>{};
  final _lists = <String, Playlist>{};
  final _remote = <String, RemotePlaylist>{};

  void _take(SearchView? v) {
    if (v == null) return;
    _songs
      ..addAll(v.tracks)
      ..addAll(v.versions);
    for (final a in v.albums) {
      _albums.putIfAbsent('${a.title}|${a.artistDisplay}'.toLowerCase(), () => a);
    }
    for (final a in v.artists) {
      _artists.putIfAbsent(artistKey(a), () => a);
    }
    for (final p in v.localPlaylists) {
      _lists.putIfAbsent(p.id, () => p);
    }
    for (final p in v.remotePlaylists) {
      _remote.putIfAbsent(p.providerRef, () => p);
    }
  }

  Future<void> _remember(String q) async {
    try {
      final data = ref.read(browseDataProvider);
      final before = await data.recentSearches();
      await data.saveRecentSearches([q, ...before.where((s) => s.toLowerCase() != q.toLowerCase())].take(10).toList());
      ref.invalidate(recentSearchesProvider);
    } catch (_) {/* the search itself worked */}
  }

  Future<void> _play(Track t, String q) async {
    _remember(q);
    if (await explainNoSource(context, ref, t) || !mounted) return;
    final p = tapPlayFor(ref.read(searchTapPlaysProvider).value ?? SearchTapPlays.song, t, q);
    await playCollection(context, ref, tracks: p.tracks, ctx: p.ctx, start: t);
  }

  @override
  Widget build(BuildContext context) {
    final q = ref.watch(pcQueryProvider);
    if (q != _for) {
      _for = q;
      _songs = newTrackList();
      _albums.clear();
      _artists.clear();
      _lists.clear();
      _remote.clear();
    }
    if (q.isEmpty) return const _Before();

    final offline = ref.watch(isOfflineProvider);
    final online = ref.watch(searchProvider(q));
    final local = offline ? null : ref.watch(searchLocalProvider(q));
    _take(local?.value);
    _take(online.value);
    final saved = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final items = PcItems(context, ref);

    final songs = [for (final t in _songs.items) if (trackPlayable(t, saved, offline || _show == _Show.here)) t];
    final done = online.hasError || (online.value?.done ?? false);
    final nothing = songs.isEmpty && (_show == _Show.here || (_albums.isEmpty && _artists.isEmpty && _lists.isEmpty && _remote.isEmpty));
    final failed = online.value?.failedSources ?? const <String>[];
    bool on(_Show s) => _show == _Show.all || _show == s;
    final all = _show == _Show.all;
    void more(_Show s) => setState(() => _show = s);
    Widget head(String text, _Show s, int n, int few) => SliverToBoxAdapter(
      child: PcSection(text, trailing: all && n > few ? PcButton('Show all', quiet: true, onTap: () => more(s)) : null),
    );

    final status = offline
        ? 'Offline, music on this PC only'
        : online.hasError
        ? 'Your sources didn’t answer'
        : !done
        ? 'Still searching'
        : failed.isNotEmpty
        ? 'No answer from ${failed.length < 3 ? failed.join(' and ') : '${failed.length} sources'}'
        : null;

    return PcPage(
      slivers: [
        SliverToBoxAdapter(child: PcTitle('Results for “$q”')),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
            child: Row(
              children: [
                Expanded(
                  child: Transform.translate(
                    offset: Offset(-px(10), 0),
                    child: PcTabs<_Show>(
                      tabs: const [(_Show.all, 'Everything'), (_Show.songs, 'Songs'), (_Show.albums, 'Albums'), (_Show.artists, 'Artists'), (_Show.playlists, 'Playlists'), (_Show.here, 'On this PC')],
                      selected: _show,
                      onChanged: more,
                      line: false,
                    ),
                  ),
                ),
                if (status != null) Semantics(liveRegion: true, child: Text(status, style: PcType.meta)),
                if (online.hasError || failed.isNotEmpty) ...[SizedBox(width: px(8)), PcButton('Try again', onTap: () => ref.invalidate(searchProvider(q)))],
              ],
            ),
          ),
        ),
        if (nothing && _show == _Show.here)
          const SliverToBoxAdapter(child: PcEmpty('None of these are on this PC', 'Songs you download, and songs in your music folders, show up here.'))
        else if (nothing && !done)
          SliverToBoxAdapter(child: Padding(padding: EdgeInsets.all(PcSize.gutter), child: const LoadingSkeleton(caption: 'Asking your sources', rows: 5)))
        else if (nothing)
          SliverToBoxAdapter(
            child: PcEmpty(
              online.hasError ? 'Couldn’t search' : 'No results for “$q”',
              online.hasError
                  ? 'Check your internet, then try again.'
                  : offline
                  ? 'You are offline, so only music on this PC was searched.'
                  : 'Check the spelling, or try fewer words.',
            ),
          ),
        if ((on(_Show.songs) || _show == _Show.here) && songs.isNotEmpty) ...[
          head('Songs', _Show.songs, songs.length, 5),
          PcSongs(
            tracks: all ? songs.take(5).toList() : songs,
            onPlay: (t) => _play(t, q),
            // Which version it is, for one whose name is cut off or alike.
            notes: {for (final t in songs) if (versionLabel(t.title) case final v when v != 'Version') t.id: v},
          ),
        ],
        if (on(_Show.artists) && _artists.isNotEmpty && !offline) ...[
          head('Artists', _Show.artists, _artists.length, 4),
          PcGrid([for (final a in _artists.values) items.artist(a)], rows: all ? 1 : null),
        ],
        if (on(_Show.albums) && _albums.isNotEmpty) ...[
          head('Albums', _Show.albums, _albums.length, 4),
          PcGrid([for (final a in _albums.values) items.album(a)], rows: all ? 1 : null),
        ],
        if (on(_Show.playlists) && (_lists.isNotEmpty || _remote.isNotEmpty)) ...[
          head('Playlists', _Show.playlists, _lists.length + _remote.length, 4),
          PcGrid([for (final p in _lists.values) items.playlist(p), for (final p in _remote.values) items.remote(p)], rows: all ? 1 : null),
        ],
        if (offline)
          SliverToBoxAdapter(
            child: Consumer(
              builder: (_, ref, _) {
                final n = ref.watch(moreOnlineProvider((q, songs.length + _albums.length + _artists.length + _lists.length + _remote.length))).value ?? 0;
                if (n <= 0) return const SizedBox.shrink();
                return Padding(padding: EdgeInsets.fromLTRB(PcSize.gutter, px(24), PcSize.gutter, 0), child: Text("$n more ${n == 1 ? 'result' : 'results'} when you're back online", style: PcType.meta));
              },
            ),
          ),
      ],
    );
  }
}

/// Before anything is typed: what you looked for last.
class _Before extends ConsumerWidget {
  const _Before();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recent = ref.watch(recentSearchesProvider).value ?? const <String>[];
    Future<void> save(List<String> next) async {
      await ref.read(browseDataProvider).saveRecentSearches(next);
      ref.invalidate(recentSearchesProvider);
    }

    return PcPage(
      slivers: [
        const SliverToBoxAdapter(child: PcTitle('Search')),
        if (recent.isEmpty)
          const SliverToBoxAdapter(child: PcEmpty('Type to search', 'Find songs, albums, artists and playlists. Ctrl+F brings you to the search box from anywhere.'))
        else ...[
          SliverToBoxAdapter(child: PcSection('Recent searches', trailing: PcButton('Clear', quiet: true, onTap: () => save(const [])))),
          SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter - px(12)),
            sliver: SliverList.builder(
              itemCount: recent.length,
              itemBuilder: (context, i) => PcTap(
                onTap: () => pcSearchFill.value = recent[i],
                child: Padding(
                  padding: EdgeInsets.fromLTRB(px(12), px(4), px(4), px(4)),
                  child: Row(
                    children: [
                      SereneIcon(SereneIcons.clock, size: px(15), color: SereneColors.ink2),
                      SizedBox(width: px(14)),
                      Expanded(child: Text(recent[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.row)),
                      PcIcon(SereneIcons.close, name: 'Forget “${recent[i]}”', size: 30, glyph: 13, onTap: () => save([for (final r in recent) if (r != recent[i]) r])),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
