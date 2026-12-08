/// Search (board 05): field, chips online, Top result, Songs and
/// "Albums and playlists"; offline only what can play, with an offline pill.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderOffstage;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart';
import '../../../../design/design.dart';
import '../actions.dart';
import '../async_view.dart';
import '../data.dart';
import '../feature_providers.dart';
import '../fold_away.dart';
import '../helpers.dart';
import '../library_search.dart';
import '../nav.dart';
import '../providers.dart';
import '../rise_once.dart';
import '../widgets.dart';
import 'search/more_results.dart';
import 'search/no_source.dart';
import 'search/tap_plays.dart';
import 'search/timing.dart';
import 'search/versions.dart';

/// Album / playlist circles shown in the main (All) results.
const maxMainCircles = 4;

/// A cover that decodes at about its display size ([logical] dp) instead of full size.
ImageProvider? _small(
  BuildContext context,
  String? url, [
  double logical = 120,
]) {
  final img = imageFor(url);
  if (img == null) return null;
  final px = (dp(logical) * MediaQuery.devicePixelRatioOf(context)).round();
  return ResizeImage.resizeIfNeeded(px, null, img);
}

const _baseChips = ['All', 'Songs', 'Albums', 'Artists', 'Playlists'];
const _localChip = 'Local';
const _allChips = [..._baseChips, _localChip];

class SearchPage extends ConsumerStatefulWidget {
  const SearchPage({super.key, this.initialQuery = ''});

  /// Query typed in at start (tests and deep links).
  final String initialQuery;
  @override
  ConsumerState<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ConsumerState<SearchPage> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  Timer? _debounce;
  String _query = '';
  String _chip = 'All';
  bool _disposed = false;
  bool _wasHidden = false;

  /// The first screenful of a result list arrives with the stagger, once per search.
  final _rise = RiseOnce();
  _Placed _placed = _Placed();

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.isNotEmpty) {
      _controller.text = widget.initialQuery;
      _query = widget.initialQuery.trim();
      SearchTiming.begin(_query);
    }
    // The tab stays alive (IndexedStack) with its field still focused, so the
    // keyboard came back on return. Drop focus when the tab goes out of view.
    SchedulerBinding.instance.addPersistentFrameCallback(_watchHidden);
  }

  void _watchHidden(Duration _) {
    if (_disposed || !mounted || !_focus.hasFocus) return;
    final hidden = _isOffstage();
    if (hidden && !_wasHidden) _focus.unfocus();
    _wasHidden = hidden;
  }

  bool _isOffstage() {
    var o = context.findRenderObject()?.parent;
    while (o != null) {
      if (o is RenderOffstage && o.offstage) return true;
      o = o.parent;
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _setQuery(String q) {
    if (q == _query) return;
    if (q.isNotEmpty) SearchTiming.begin(q);
    _rise.reset();
    _placed = _Placed();
    setState(() => _query = q);
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    final q = v.trim();
    if (q.isEmpty) return _setQuery('');
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (mounted) _setQuery(q);
    });
  }

  void _set(String q) {
    _debounce?.cancel();
    _controller.text = q;
    _controller.selection = TextSelection.collapsed(offset: q.length);
    _setQuery(q.trim());
  }

  Future<void> _remember() async {
    if (_query.isEmpty) return;
    final data = ref.read(browseDataProvider);
    try {
      final cur = await data.recentSearches();
      final next = [
        _query,
        ...cur.where((s) => s.toLowerCase() != _query.toLowerCase()),
      ].take(10).toList();
      await data.saveRecentSearches(next);
      ref.invalidate(recentSearchesProvider);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final offline = ref.watch(isOfflineProvider);
    // The chips never move: the five fixed ones, then Local added at the end when
    // offline or when the results hold songs from this phone. They only rebuild
    // when the (debounced) query changes, not on each key.
    final localHere =
        _query.isNotEmpty &&
        (ref
                .watch(searchProvider(_query))
                .value
                ?.tracks
                .any((t) => t.isLocal) ??
            false);
    final labels = [
      ..._baseChips,
      if (offline || localHere || _chip == _localChip) _localChip,
    ];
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
              focusNode: _focus,
              onClear: () {
                _debounce?.cancel();
                _controller.clear();
                _setQuery('');
              },
            ),
          ),
          SizedBox(height: dp(24)),
          if (offline)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
              child: OfflinePill(label: 'Offline · only songs on this phone'),
            ),
          if (offline && _query.isNotEmpty) SizedBox(height: dp(16)),
          if (_query.isNotEmpty)
            ChipRow(
              key: const ValueKey('search-chips'),
              labels: labels,
              selected: labels.indexOf(_chip).clamp(0, labels.length - 1),
              onSelected: (i) => setState(() => _chip = labels[i]),
            ),
          Expanded(
            child: _query.isEmpty
                ? _Recents(onPick: _set, onStart: _focus.requestFocus)
                : _Results(
                    query: _query,
                    chip: _allChips.indexOf(_chip),
                    onOpened: _remember,
                    key: ValueKey(_query),
                    placed: _placed,
                    rise: _rise,
                    onClear: () {
                      _debounce?.cancel();
                      _controller.clear();
                      _setQuery('');
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// A group that arrives after the first paint fades in below what is already there,
/// over the design's medium time (plan #162): nothing on screen moves.
class _LateGroup extends StatelessWidget {
  const _LateGroup({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: 0, end: 1),
    duration: SereneMotion.reduced(context)
        ? SereneMotion.fast
        : SereneMotion.medium,
    curve: SereneMotion.enter,
    builder: (_, t, child) => Opacity(opacity: t, child: child),
    child: child,
  );
}

class _Recents extends ConsumerWidget {
  const _Recents({required this.onPick, required this.onStart});
  final ValueChanged<String> onPick;
  final VoidCallback onStart;

  Future<void> _save(WidgetRef ref, List<String> next) async {
    try {
      await ref.read(browseDataProvider).saveRecentSearches(next);
    } catch (_) {}
    ref.invalidate(recentSearchesProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recents = ref.watch(recentSearchesProvider).value ?? const <String>[];
    if (recents.isEmpty) {
      return SereneEmptyState(
        message: 'Nothing searched yet. Find something to play.',
        actionLabel: 'Start typing',
        onAction: onStart,
      );
    }
    return ListView(
      padding: EdgeInsets.only(top: dp(34)),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
          child: Row(
            children: [
              Expanded(
                child: Text('Recent searches', style: SereneType.section),
              ),
              SereneTextButton('Clear all', key: const ValueKey('clear-recents'), onPressed: () => _save(ref, const []), tone: TextButtonTone.ink, strong: false),
            ],
          ),
        ),
        SizedBox(height: dp(6)),
        for (final s in recents)
          Padding(
            key: ValueKey('recent-$s'),
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: FoldAwayBuilder(
              onFolded: () => _save(ref, [
                for (final r in recents)
                  if (r != s) r,
              ]),
              builder: (context, fold) => MediaRow(
                title: s,
                compact: true,
                cover: const CoverArt(
                  icon: SereneIcons.clock,
                  color: SereneColors.surface2,
                ),
                trailing: IconCircleButton(
                  icon: SereneIcons.close,
                  tooltip: 'Remove "$s"',
                  size: 52,
                  onPressed: fold,
                ),
                onTap: () => onPick(s),
              ),
            ),
          ),
      ],
    );
  }
}

class _Results extends ConsumerWidget {
  const _Results({
    super.key,
    required this.placed,
    required this.query,
    required this.chip,
    required this.onOpened,
    required this.rise,
    required this.onClear,
  });
  final _Placed placed;
  final String query;
  final int chip;
  final VoidCallback onOpened;
  final RiseOnce rise;
  final VoidCallback onClear;

  Widget _gap(double px) => SizedBox(height: dp(px));

  Widget _grid(List<Widget> children) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
    child: Wrap(spacing: dp(40), runSpacing: dp(24), children: children),
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(searchProvider(query));
    final offline = ref.watch(isOfflineProvider);
    // The fast on-device search and the library search answer first; they are
    // the top groups. Offline the main search already is the on-device one.
    final localAsync = offline ? null : ref.watch(searchLocalProvider(query));
    final libAsync = ref.watch(libraryMatchesProvider(query));
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final counts =
        _ok(ref.watch(downloadCountsProvider)) ??
        const <String, DownloadCount>{};
    final playingId = ref.watch(nowPlayingIdProvider);
    final tapMode =
        ref.watch(searchTapPlaysProvider).value ?? SearchTapPlays.song;
    final localSongs = [
      for (final t in localAsync?.value?.tracks ?? const <Track>[])
        if (trackPlayable(t, dl, offline) && (chip == 0 || chip == 1 || chip == 5)) t,
    ];
    final libAll = [
      for (final m in libAsync.value ?? const <LibraryMatch>[])
        if ((chip == 0 || chip == 1) && trackPlayable(m.track, dl, offline)) m,
    ];
    final hasFast = localSongs.isNotEmpty || libAll.isNotEmpty;
    // The streaming search: its first update is the on-device matches (already shown by
    // the top groups), so the online sections wait for the first update after a plugin
    // finished (or the last one) and are then frozen as the base. Later updates only add
    // a "More results" group at the bottom, so nothing already on screen moves.
    // Going offline or online starts a new search stream: forget what the old one froze.
    if (placed.offline != null && placed.offline != offline) {
      placed.firstPending = null;
      placed.base = null;
    }
    placed.offline = offline;
    final view = online.value;
    if (view != null) {
      placed.firstPending ??= view.pending.length;
      if (placed.base == null && (view.done || view.pending.isEmpty || view.pending.length < placed.firstPending!)) {
        placed.base = view;
      }
    }
    final base = placed.base;
    // Where the fast groups go is decided once, when the first rows show: on top if
    // they were ready by then, else last (they fade in below, nothing moves).
    if (!placed.decided && (base != null || hasFast)) {
      placed.decided = true;
      placed.localTop = localAsync == null || localAsync.hasValue;
      placed.libTop = libAsync.hasValue;
    }
    // Show the list as soon as the online results or anything fast is there; a
    // skeleton (after 300 ms) only while there is nothing at all.
    final AsyncValue<bool> ready = (base != null || hasFast)
        ? const AsyncData(true)
        : online.hasError
        ? AsyncError<bool>(online.error!, online.stackTrace ?? StackTrace.empty)
        : const AsyncLoading<bool>();
    final settled =
        (online.hasError || (view?.done ?? false)) && !(localAsync?.isLoading ?? false) && !libAsync.isLoading;
    return SereneAsyncView<bool>(
      key: ValueKey('results-$query'),
      value: ready,
      failedLabel: 'Couldn’t search · Try again',
      onRetry: () => ref.invalidate(searchProvider(query)),
      builder: (_) {
        final raw = base ?? const SearchView();
        SchedulerBinding.instance.addPostFrameCallback((_) {
          SearchTiming.firstResult(query);
          if (settled) SearchTiming.allResults(query);
        });
        // Offline shows only what can play.
        bool keep(String id) => !offline || (counts[id]?.any ?? true);
        final localOnly = chip == 5; // the Local chip: songs from this phone
        // Songs already shown in a top group are not repeated below.
        final topIds = {
          if (placed.localTop) for (final t in localSongs) t.id,
          if (placed.libTop) for (final m in libAll) m.track.id,
        };
        final tracks = [
          for (final t in raw.tracks)
            if (trackPlayable(t, dl, offline) && (!localOnly || t.isLocal) && !topIds.contains(t.id)) t,
        ];
        final splitVersions = [
          for (final t in raw.versions)
            if (trackPlayable(t, dl, offline)) t,
        ];
        final albums = [
          for (final a in raw.albums)
            if (keep(a.id)) a,
        ];
        final playlists = [
          for (final p in raw.localPlaylists)
            if (keep(p.id)) p,
        ];
        final remote = offline ? const <RemotePlaylist>[] : raw.remotePlaylists;
        final artists = offline ? const <Artist>[] : raw.artists;

        final showSongs = chip == 0 || chip == 1 || localOnly;
        final showAlbums = chip == 0 || chip == 2;
        final showArtists = chip == 0 || chip == 3;
        final showLists = chip == 0 || chip == 4;
        // Songs the library search found that the main results do not hold (typos, lyrics,
        // file names, credits). It arrives on its own, after the main results.
        final mainIds = {for (final t in tracks) t.id, for (final t in splitVersions) t.id};
        final libRaw = libAll;
        final hasAny =
            hasFast ||
            libRaw.any((m) => !mainIds.contains(m.track.id) && trackPlayable(m.track, dl, offline)) ||
            (showSongs && tracks.isNotEmpty) ||
            (chip == 0 && splitVersions.isNotEmpty) ||
            (showAlbums && albums.isNotEmpty) ||
            (showArtists && artists.isNotEmpty) ||
            (showLists && (playlists.isNotEmpty || remote.isNotEmpty));
        if (!hasAny) {
          return SereneEmptyState(
            message: offline
                ? 'Nothing on this phone matches “$query”. Try again when you are online.'
                : 'No results for “$query”. Check the spelling or try fewer words.',
            actionLabel: 'Clear search',
            onAction: onClear,
          );
        }
        // What a tap plays: just the song, its album or its artist (setting search.tapPlays).
        Future<void> play(Track t) async {
          onOpened();
          if (await explainNoSource(context, ref, t)) return;
          if (!context.mounted) return;
          final p = tapPlayFor(tapMode, t, query);
          playCollection(context, ref, tracks: p.tracks, ctx: p.ctx, start: t);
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
              image: _small(context, artist.artworkUrl, 240),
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
              image: _small(context, t.artworkUrl, 240),
              gradient: coverFor(t.artworkUrl, t.albumId ?? t.id),
              downloaded: dl.contains(t.id),
              playing: playingId == t.id,
              onTap: () => play(t),
              onPlayPause: () => play(t),
              onArtistTap: t.artists.any((a) => a.artistId.isNotEmpty)
                  ? () => openTrackArtist(context, t)
                  : null,
            );
          } else if (albums.isNotEmpty) {
            final a = albums.first;
            topAlbumId = a.id;
            top = TopResultCard(
              title: a.title,
              subtitle: 'Album · ${a.artistDisplay}',
              image: _small(context, a.artworkUrl, 240),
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

        final songs = chip == 0
            ? [
                for (final t in tracks)
                  if (t != topTrack) t,
              ].take(5).toList()
            : tracks;
        // Other versions come only from the main results (titles with "(Live)",
        // "- Slowed" ...): no second plugin round-trip.
        final versionRows = chip == 0
            ? mergeVersions(
                const <TrackVersion>[],
                splitVersions,
                exceptId: topTrack?.id,
                keep: (t) => trackPlayable(t, dl, offline) && !topIds.contains(t.id),
              )
            : const <VersionRow>[];
        final versions = [for (final r in versionRows) r.track];
        final showVersions = versions.isNotEmpty;
        final shownIds = {...mainIds, ...versions.map((t) => t.id), ?topTrack?.id};
        // The fast groups: on top when they were ready with the first rows, else last.
        final localRows = (placed.localTop ? localSongs : [for (final t in localSongs) if (!shownIds.contains(t.id)) t]).take(5).toList();
        final libraryRows = [
          for (final m in libRaw)
            if (placed.libTop || (!shownIds.contains(m.track.id) && !localRows.any((t) => t.id == m.track.id))) m,
        ].take(8).toList();
        // What a later update added to the frozen base (chip All only).
        final baseTrackIds = {for (final t in base?.tracks ?? const <Track>[]) t.id, for (final t in base?.versions ?? const <Track>[]) t.id};
        final moreTracks = view == null || base == null || chip != 0 || identical(view, base)
            ? const <Track>[]
            : [
                for (final t in view.tracks)
                  if (!baseTrackIds.contains(t.id) && !shownIds.contains(t.id) && !localRows.any((l) => l.id == t.id) && !topIds.contains(t.id) && trackPlayable(t, dl, offline)) t,
              ].take(8).toList();
        final baseAlbumIds = {for (final a in base?.albums ?? const <Album>[]) a.id};
        final moreAlbums = view == null || base == null || chip != 0 || identical(view, base)
            ? const <Album>[]
            : [for (final a in view.albums) if (!baseAlbumIds.contains(a.id)) a].take(4).toList();
        final baseArtistIds = {for (final a in base?.artists ?? const <Artist>[]) a.id};
        final moreArtists = view == null || base == null || chip != 0 || identical(view, base) || offline
            ? const <Artist>[]
            : [for (final a in view.artists) if (!baseArtistIds.contains(a.id)) a].take(4).toList();
        Widget fastGroup(Key key, String title, Widget rows, bool top) {
          final g = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [SectionHeader(title: title), _gap(6), rows]);
          return top ? KeyedSubtree(key: key, child: g) : _LateGroup(key: key, child: g);
        }
        Widget localGroup() => fastGroup(
          ValueKey('local-$query'),
          'On this phone',
          Column(children: [
            for (final t in localRows)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                child: BrowseTrackRow(track: t, subtitle: 'Song · ${t.artistDisplay}', onPlay: () => play(t)),
              ),
          ]),
          placed.localTop,
        );
        Widget libraryGroup() => fastGroup(
          ValueKey('library-$query'),
          'In your library',
          Column(children: [
            for (final m in libraryRows)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                // Says why it matched: "in lyrics · Mara Ellis".
                child: BrowseTrackRow(
                  track: m.track,
                  subtitle: '${m.label} · ${m.track.artistDisplay}',
                  onPlay: () => play(m.track),
                ),
              ),
          ]),
          placed.libTop,
        );

        // Circles: albums and playlists together (All), or the one kind.
        final circles = <Widget>[
          if (showAlbums)
            for (final a in albums)
              AlbumCard(
                title: a.title,
                image: _small(context, a.artworkUrl),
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
                image: _small(context, p.coverUrl),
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
                image: _small(context, p.artworkUrl),
                gradient: coverFor(p.artworkUrl, p.providerRef),
                coverSize: dp(120),
                onTap: () {
                  onOpened();
                  openRemotePlaylist(context, p);
                },
              ),
        ];
        // The main results show 4 circles (the Albums / Playlists chips show them all).
        if (chip == 0 && circles.length > maxMainCircles) {
          circles.removeRange(maxMainCircles, circles.length);
        }
        final circlesTitle = chip == 2
            ? 'Albums'
            : (chip == 4 ? 'Playlists' : 'Albums and playlists');
        final shown =
            (top != null && topTrack == null ? 1 : 0) +
            (topTrack != null ? 1 : 0) +
            songs.length +
            (showVersions ? versions.length : 0) +
            circles.length +
            (showArtists ? artists.length : 0);

        final items = <Widget>[
          if (placed.localTop && localRows.isNotEmpty) localGroup(),
          if (placed.libTop && libraryRows.isNotEmpty) libraryGroup(),
          if (top != null) ...[
            const SectionHeader(title: 'Top result'),
            _gap(16),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: SereneSpace.gutter,
              ),
              child: top,
            ),
          ],
          if (showSongs && songs.isNotEmpty) ...[
            const SectionHeader(title: 'Songs'),
            _gap(6),
            for (final t in songs)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: SereneSpace.gutter,
                ),
                child: BrowseTrackRow(
                  track: t,
                  subtitle: 'Song · ${t.artistDisplay}',
                  onPlay: () => play(t),
                ),
              ),
          ],
          if (circles.isNotEmpty) ...[
            SectionHeader(title: circlesTitle),
            _gap(16),
            _grid(circles),
          ],
          if (showArtists && artists.isNotEmpty) ...[
            const SectionHeader(title: 'Artists'),
            _gap(16),
            _grid([
              for (final a in artists)
                ArtistCircle(
                  name: a.name,
                  image: _small(context, a.artworkUrl),
                  gradient: coverFor(a.artworkUrl, a.id),
                  coverSize: dp(120),
                  onTap: () {
                    onOpened();
                    openArtist(context, a.id);
                  },
                ),
            ]),
          ],
          // Late arrivals go last, so nothing already on screen moves (plan #162).
          if (showVersions)
            _LateGroup(
              key: ValueKey('versions-$query'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(title: 'Other versions'),
                  _gap(6),
                  for (final r in versionRows)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: SereneSpace.gutter,
                      ),
                      child: BrowseTrackRow(
                        track: r.track,
                        subtitle: '${r.label} · ${r.track.artistDisplay}',
                        onPlay: () => play(r.track),
                      ),
                    ),
                ],
              ),
            ),
          if (!placed.localTop && localRows.isNotEmpty) localGroup(),
          if (!placed.libTop && libraryRows.isNotEmpty) libraryGroup(),
          // Results that a later plugin added after the base was frozen: last, fading in.
          if (moreTracks.isNotEmpty || moreAlbums.isNotEmpty || moreArtists.isNotEmpty)
            _LateGroup(
              key: ValueKey('more-$query'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SectionHeader(title: 'More results'),
                  _gap(6),
                  for (final t in moreTracks)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
                      child: BrowseTrackRow(track: t, subtitle: 'Song · ${t.artistDisplay}', onPlay: () => play(t)),
                    ),
                  if (moreAlbums.isNotEmpty || moreArtists.isNotEmpty) ...[
                    _gap(16),
                    _grid([
                      for (final a in moreAlbums)
                        AlbumCard(
                          title: a.title,
                          image: _small(context, a.artworkUrl),
                          gradient: coverFor(a.artworkUrl, a.id),
                          coverSize: dp(120),
                          onTap: () {
                            onOpened();
                            openAlbum(context, a.id);
                          },
                        ),
                      for (final a in moreArtists)
                        ArtistCircle(
                          name: a.name,
                          image: _small(context, a.artworkUrl),
                          gradient: coverFor(a.artworkUrl, a.id),
                          coverSize: dp(120),
                          onTap: () {
                            onOpened();
                            openArtist(context, a.id);
                          },
                        ),
                    ]),
                  ],
                ],
              ),
            ),
          // Plugins are still answering: one quiet line at the very end (it only ever leaves).
          if (view != null && !view.done && view.pending.isNotEmpty && !offline)
            Padding(
              key: const ValueKey('searching-online'),
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(28), SereneSpace.gutter, 0),
              child: Text('Searching online…', style: SereneType.meta.copyWith(color: SereneColors.ink3)),
            ),
          // The online search failed, or some sources did: the results that arrived stay, and
          // a quiet pill says so, last. One failed source is named; try again re-runs the search.
          if (online.hasError || (view?.failedSources.isNotEmpty ?? false))
            Padding(
              key: const ValueKey('search-failed-pill'),
              padding: EdgeInsets.only(top: dp(28)),
              child: FailedSectionPill(
                label: !online.hasError && view!.failedSources.length == 1
                    ? 'Couldn’t reach ${view.failedSources.first} · Try again'
                    : 'Couldn’t search online · Try again',
                onRetry: () => ref.invalidate(searchProvider(query)),
              ),
            ),
          if (offline) _MoreOnline(query: query, shown: shown),
        ];
        // Built lazily: only the rows on screen are laid out.
        return ListView.builder(
          padding: EdgeInsets.only(bottom: dp(40)),
          itemCount: items.length,
          itemBuilder: (_, i) => rise.item(i, items[i]),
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
      padding: EdgeInsets.fromLTRB(
        SereneSpace.gutter,
        dp(44),
        SereneSpace.gutter,
        0,
      ),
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

/// Where the fast groups went, decided once per query when the first results
/// show, so groups that arrive later never push rows already on screen.
class _Placed {
  bool decided = false;
  bool localTop = false;
  bool libTop = false;

  /// Streaming search: plugins pending at the first update, and the update the online
  /// sections were frozen at.
  int? firstPending;
  bool? offline;
  SearchView? base;
}
