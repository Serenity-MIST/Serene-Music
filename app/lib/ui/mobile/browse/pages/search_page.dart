/// Search (board 05): field, chips online, Top result, Songs and
/// "Albums and playlists"; offline only what can play, with an offline pill.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../actions.dart';
import '../data.dart';
import '../helpers.dart';
import '../nav.dart';
import '../providers.dart';
import '../widgets.dart';
import 'search/more_results.dart';
import 'search/versions.dart';

const _chips = ['All', 'Songs', 'Albums', 'Artists', 'Playlists'];

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.initialQuery = ''});

  /// Query typed in at start (tests and deep links).
  final String initialQuery;
  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  String _query = '';
  int _chip = 0;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.isNotEmpty) {
      _controller.text = widget.initialQuery;
      _query = widget.initialQuery.trim();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted) setState(() => _query = v.trim());
    });
  }

  void _set(String q) {
    _controller.text = q;
    _controller.selection = TextSelection.collapsed(offset: q.length);
    setState(() => _query = q.trim());
  }

  Future<void> _remember() async {
    if (_query.isEmpty) return;
    final data = ref.read(browseDataProvider);
    try {
      final cur = await data.recentSearches();
      final next = [_query, ...cur.where((s) => s.toLowerCase() != _query.toLowerCase())].take(10).toList();
      await data.saveRecentSearches(next);
      ref.invalidate(recentSearchesProvider);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final offline = ref.watch(isOfflineProvider);
    return PageFrame(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: SereneSpace.screenTop),
          const PageHeader(title: 'Search'),
          SizedBox(height: dp(24)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: SearchField(
              controller: _controller,
              hint: offline ? 'Search this phone' : 'Songs, albums, artists',
              onChanged: _onChanged,
              onClear: () {
                _controller.clear();
                setState(() => _query = '');
              },
            ),
          ),
          SizedBox(height: dp(24)),
          if (offline)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
              child: OfflinePill(label: 'Offline · only songs on this phone'),
            )
          else if (_query.isNotEmpty)
            ChipRow(labels: _chips, selected: _chip, onSelected: (i) => setState(() => _chip = i)),
          Expanded(child: _query.isEmpty ? _Recents(onPick: _set) : _Results(query: _query, chip: _chip, onOpened: _remember)),
        ],
      ),
    );
  }
}

class _Recents extends ConsumerWidget {
  const _Recents({required this.onPick});
  final ValueChanged<String> onPick;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recents = ref.watch(recentSearchesProvider).value ?? const <String>[];
    if (recents.isEmpty) {
      return const EmptyState(
        title: 'Find something to play',
        message: 'Search your sources for songs, albums, artists and playlists.',
      );
    }
    return ListView(
      padding: EdgeInsets.only(top: dp(34)),
      children: [
        SectionHeader(
          title: 'Recent searches',
          seeAllLabel: 'Clear',
          onSeeAll: () async {
            await ref.read(browseDataProvider).saveRecentSearches(const []);
            ref.invalidate(recentSearchesProvider);
          },
        ),
        SizedBox(height: dp(6)),
        for (final s in recents)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: MediaRow(
              title: s,
              compact: true,
              cover: const CoverArt(icon: SereneIcons.clock, color: SereneColors.surface2),
              onTap: () => onPick(s),
            ),
          ),
      ],
    );
  }
}

class _Results extends ConsumerWidget {
  const _Results({required this.query, required this.chip, required this.onOpened});
  final String query;
  final int chip;
  final VoidCallback onOpened;

  Widget _gap(double px) => SizedBox(height: dp(px));

  Widget _grid(List<Widget> children) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
        child: Wrap(spacing: dp(40), runSpacing: dp(24), children: children),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final res = ref.watch(searchProvider(query));
    final offline = ref.watch(isOfflineProvider);
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final counts = _ok(ref.watch(downloadCountsProvider)) ?? const <String, DownloadCount>{};
    final playingId = ref.watch(nowPlayingIdProvider);
    return AsyncView<SearchView>(
      value: res,
      errorTitle: "Couldn't search",
      onRetry: () => ref.invalidate(searchProvider(query)),
      builder: (raw) {
        // Offline shows only what can play.
        bool keep(String id) => !offline || (counts[id]?.any ?? true);
        final tracks = [for (final t in raw.tracks) if (trackPlayable(t, dl, offline)) t];
        final splitVersions = [for (final t in raw.versions) if (trackPlayable(t, dl, offline)) t];
        final albums = [for (final a in raw.albums) if (keep(a.id)) a];
        final playlists = [for (final p in raw.localPlaylists) if (keep(p.id)) p];
        final remote = offline ? const <RemotePlaylist>[] : raw.remotePlaylists;
        final artists = offline ? const <Artist>[] : raw.artists;

        final showSongs = chip == 0 || chip == 1;
        final showAlbums = chip == 0 || chip == 2;
        final showArtists = chip == 0 || chip == 3;
        final showLists = chip == 0 || chip == 4;
        final hasAny = (showSongs && tracks.isNotEmpty) || (chip == 0 && splitVersions.isNotEmpty) ||
            (showAlbums && albums.isNotEmpty) ||
            (showArtists && artists.isNotEmpty) ||
            (showLists && (playlists.isNotEmpty || remote.isNotEmpty));
        if (!hasAny) {
          return EmptyState(
            title: 'No results for “$query”',
            message: offline ? 'Nothing on this phone matches. Try again when you are online.' : 'Check the spelling or try fewer words.',
          );
        }
        final ctx = PlayContext(contextType: ContextType.search, title: 'Search: $query');
        void play(Track t) {
          onOpened();
          playCollection(context, ref, tracks: tracks, ctx: ctx, start: t);
        }

        Widget? top;
        Track? topTrack;
        String? topAlbumId;
        if (chip == 0) {
          final artist = artists.firstWhere(
            (a) => a.name.toLowerCase() == query.toLowerCase(),
            orElse: () => const Artist(id: '', name: '', genres: []),
          );
          if (artist.id.isNotEmpty) {
            top = TopResultCard(
              title: artist.name,
              subtitle: 'Artist',
              image: imageFor(artist.artworkUrl),
              gradient: coverFor(artist.artworkUrl, artist.id),
              heroTag: CoverHero.tag(artist.id),
              onTap: () {
                onOpened();
                openArtist(context, artist.id);
              },
            );
          } else if (tracks.isNotEmpty) {
            final t = tracks.first;
            topTrack = t;
            top = TopResultCard(
              title: t.title,
              subtitle: 'Song · ${t.artistDisplay}',
              image: imageFor(t.artworkUrl),
              gradient: coverFor(t.artworkUrl, t.albumId ?? t.id),
              downloaded: dl.contains(t.id),
              playing: playingId == t.id,
              onTap: () => play(t),
              onPlayPause: () => play(t),
              onArtistTap: t.artists.any((a) => a.artistId.isNotEmpty) ? () => openTrackArtist(context, t) : null,
            );
          } else if (albums.isNotEmpty) {
            final a = albums.first;
            topAlbumId = a.id;
            top = TopResultCard(
              title: a.title,
              subtitle: 'Album · ${a.artistDisplay}',
              image: imageFor(a.artworkUrl),
              gradient: coverFor(a.artworkUrl, a.id),
              heroTag: CoverHero.tag(a.id),
              downloaded: counts[a.id]?.all ?? false,
              onTap: () {
                onOpened();
                openAlbum(context, a.id);
              },
            );
          }
        }

        final songs = chip == 0 ? [for (final t in tracks) if (t != topTrack) t].take(5).toList() : tracks;
        // The core's other versions of the top song, merged with the title-split ones.
        final coreVersions = topTrack == null || chip != 0
            ? const <TrackVersion>[]
            : (ref.watch(otherVersionsProvider(topTrack.id)).value ?? const <TrackVersion>[]);
        final versionRows = chip == 0
            ? mergeVersions(coreVersions, splitVersions, exceptId: topTrack?.id, keep: (t) => trackPlayable(t, dl, offline))
            : const <VersionRow>[];
        final versions = [for (final r in versionRows) r.track];
        final showVersions = versions.isNotEmpty;

        // Circles: albums and playlists together (All), or the one kind.
        final circles = <Widget>[
          if (showAlbums)
            for (final a in albums)
              AlbumCard(
                title: a.title,
                image: imageFor(a.artworkUrl),
                gradient: coverFor(a.artworkUrl, a.id),
                coverSize: dp(120),
                downloaded: counts[a.id]?.all ?? false,
                heroTag: a.id == topAlbumId ? null : CoverHero.tag(a.id),
                onTap: () {
                  onOpened();
                  openAlbum(context, a.id);
                },
              ),
          if (showLists)
            for (final p in playlists)
              AlbumCard(
                title: p.name,
                image: imageFor(p.coverUrl),
                gradient: coverFor(p.coverUrl, p.id),
                coverSize: dp(120),
                downloaded: counts[p.id]?.all ?? false,
                heroTag: CoverHero.tag(p.id),
                onTap: () {
                  onOpened();
                  openPlaylist(context, p.id);
                },
              ),
          if (showLists)
            for (final p in remote)
              AlbumCard(
                title: p.title,
                image: imageFor(p.artworkUrl),
                gradient: coverFor(p.artworkUrl, p.providerRef),
                coverSize: dp(120),
                onTap: () {
                  onOpened();
                  openRemotePlaylist(context, p);
                },
              ),
        ];
        final circlesTitle = chip == 2 ? 'Albums' : (chip == 4 ? 'Playlists' : 'Albums and playlists');
        final shown = (top != null && topTrack == null ? 1 : 0) + (topTrack != null ? 1 : 0) + songs.length + (showVersions ? versions.length : 0) + circles.length + (showArtists ? artists.length : 0);

        return ListView(
          padding: EdgeInsets.only(bottom: dp(40)),
          children: [
            if (top != null) ...[
              _gap(34),
              const SectionHeader(title: 'Top result'),
              _gap(16),
              Padding(padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter), child: top),
            ],
            if (showSongs && songs.isNotEmpty) ...[
              _gap(34),
              const SectionHeader(title: 'Songs'),
              _gap(6),
              for (final t in songs)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                  child: BrowseTrackRow(track: t, subtitle: 'Song · ${t.artistDisplay}', onPlay: () => play(t)),
                ),
            ],
            if (showVersions) ...[
              _gap(34),
              const SectionHeader(title: 'Other versions'),
              _gap(6),
              for (final r in versionRows)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                  child: BrowseTrackRow(
                    track: r.track,
                    subtitle: '${r.label} · ${r.track.artistDisplay}',
                    onPlay: () {
                      onOpened();
                      playCollection(context, ref, tracks: versions, ctx: ctx, start: r.track);
                    },
                  ),
                ),
            ],
            if (circles.isNotEmpty) ...[
              _gap(chip == 0 ? 30 : 34),
              SectionHeader(title: circlesTitle),
              _gap(16),
              _grid(circles),
            ],
            if (showArtists && artists.isNotEmpty) ...[
              _gap(30),
              const SectionHeader(title: 'Artists'),
              _gap(16),
              _grid([
                for (final a in artists)
                  ArtistCircle(
                    name: a.name,
                    image: imageFor(a.artworkUrl),
                    gradient: coverFor(a.artworkUrl, a.id),
                    coverSize: dp(120),
                    onTap: () {
                      onOpened();
                      openArtist(context, a.id);
                    },
                  ),
              ]),
            ],
            if (offline) _MoreOnline(query: query, shown: shown),
          ],
        );
      },
    );
  }
}

/// "5 more results when you're back online" (omitted when unknown).
class _MoreOnline extends ConsumerWidget {
  const _MoreOnline({required this.query, required this.shown});
  final String query;
  final int shown;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final n = ref.watch(moreOnlineProvider((query, shown))).value ?? 0;
    if (n <= 0) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(44), SereneSpace.gutter, 0),
      child: Text(
        "$n more ${n == 1 ? 'result' : 'results'} when you're back online",
        textAlign: TextAlign.center,
        style: SereneType.meta.copyWith(color: SereneColors.ink3),
      ),
    );
  }
}

/// The value, or null while loading or failed (extras never block the page).
T? _ok<T>(AsyncValue<T> v) => v.hasValue ? v.requireValue : null;
