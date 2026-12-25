/// Search (board 05): field, chips online, Top result, Songs and
/// "Albums and playlists"; offline only what can play, with an offline pill.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderOffstage;
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/desktop/device_word.dart';
import '../../ask/ask_entry.dart';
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
import '../swipe_row.dart';
import '../widgets.dart';
import 'search/more_results.dart';
import 'search/no_source.dart';
import 'search/tap_plays.dart';
import 'search/timing.dart';
import 'search/grid.dart';
import 'search/merge.dart';
import 'search/versions.dart' show versionLabel;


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
          PageHeader(title: 'Search', onBack: Navigator.canPop(context) ? () => Navigator.maybePop(context) : null),
          SizedBox(height: dp(24)),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
            child: SearchField(
              controller: _controller,
              hint: offline ? 'Search this $deviceWord' : 'Songs, albums, artists',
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
          if (!offline && _query.isEmpty)
            Padding(
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, 0, SereneSpace.gutter, dp(24)),
              child: const AskSereneEntry(),
            ),
          if (offline)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
              child: OfflinePill(label: 'Offline · only songs on this $deviceWord'),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(searchProvider(query));
    final offline = ref.watch(isOfflineProvider);
    // The fast on-device search and the library search answer first; their songs go into
    // the same one list as everything else. Offline the main search already is the on-device one.
    final localAsync = offline ? null : ref.watch(searchLocalProvider(query));
    final libAsync = ref.watch(libraryMatchesProvider(query));
    final dl = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final counts =
        _ok(ref.watch(downloadCountsProvider)) ??
        const <String, DownloadCount>{};
    final tapMode =
        ref.watch(searchTapPlaysProvider).value ?? SearchTapPlays.song;
    final view = online.value;

    // ONE list. Whatever arrives is added at the end of what is already there (songs by
    // id, then by title + artist + length), so rows on screen never move.
    for (final t in localAsync?.value?.tracks ?? const <Track>[]) {
      placed.tracks.add(t);
    }
    for (final m in libAsync.value ?? const <LibraryMatch>[]) {
      placed.tracks.add(m.track);
    }
    if (view != null) {
      placed.tracks.addAll(view.tracks);
      placed.tracks.addAll(view.versions);
      placed.albums.addAll(view.albums);
      placed.artists.addAll(view.artists);
      for (final p in view.localPlaylists) {
        placed.playlists.putIfAbsent(p.id, () => p);
      }
      for (final p in view.remotePlaylists) {
        placed.remote.putIfAbsent(p.providerRef, () => p);
      }
    }

    // Offline shows only what can play.
    bool keep(String id) => !offline || (counts[id]?.any ?? true);
    final localOnly = chip == 5; // the Local chip: songs from this phone
    final showSongs = chip == 0 || chip == 1 || localOnly;
    final songs = showSongs
        ? [
            for (final t in placed.tracks.items)
              if (trackPlayable(t, dl, offline) && (!localOnly || t.isLocal)) t,
          ]
        : const <Track>[];
    final albums = [
      if (chip == 0 || chip == 2)
        for (final a in placed.albums.items)
          if (keep(a.id)) a,
    ];
    final artists = offline || !(chip == 0 || chip == 3) ? const <Artist>[] : placed.artists.items;
    final lists = [
      if (chip == 0 || chip == 4) ...[
        for (final p in placed.playlists.values)
          if (keep(p.id)) p,
      ],
    ];
    final remote = offline || !(chip == 0 || chip == 4) ? const <RemotePlaylist>[] : placed.remote.values.toList();

    final hasAny = songs.isNotEmpty || albums.isNotEmpty || artists.isNotEmpty || lists.isNotEmpty || remote.isNotEmpty;
    final anyYet = !placed.tracks.isEmpty || !placed.albums.isEmpty || !placed.artists.isEmpty || placed.playlists.isNotEmpty || placed.remote.isNotEmpty;
    // Show the list as soon as anything is there; a skeleton (after 300 ms) only while there
    // is nothing at all and sources are still answering.
    final finished = online.hasError || view == null ? false : (view.done || view.pending.isEmpty);
    final AsyncValue<bool> ready = (anyYet || finished)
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
        SchedulerBinding.instance.addPostFrameCallback((_) {
          SearchTiming.firstResult(query);
          if (settled) SearchTiming.allResults(query);
        });
        if (!hasAny) {
          return SereneEmptyState(
            message: offline
                ? 'Nothing on this $deviceWord matches “$query”. Try again when you are online.'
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

        final grid = <SearchGridItem>[
          for (final a in albums)
            SearchGridItem(
              title: a.title,
              subtitle: a.artistDisplay.isEmpty ? 'Album' : a.artistDisplay,
              image: _small(context, a.artworkUrl, 240),
              downloaded: counts[a.id]?.all ?? false,
              heroTag: CoverHero.tag(a.id),
              onTap: () {
                onOpened();
                openAlbum(context, a.id);
              },
            ),
          for (final a in artists)
            SearchGridItem(
              title: a.name,
              subtitle: 'Artist',
              image: _small(context, a.artworkUrl, 240),
              round: true,
              heroTag: CoverHero.tag(a.id),
              onTap: () {
                onOpened();
                openArtist(context, a.id);
              },
            ),
          for (final p in lists)
            SearchGridItem(
              title: p.name,
              subtitle: 'Playlist',
              image: _small(context, p.coverUrl, 240),
              downloaded: counts[p.id]?.all ?? false,
              heroTag: CoverHero.tag(p.id),
              onTap: () {
                onOpened();
                openPlaylist(context, p.id);
              },
            ),
          for (final p in remote)
            SearchGridItem(
              title: p.title,
              subtitle: 'Playlist',
              image: _small(context, p.artworkUrl, 240),
              onTap: () {
                onOpened();
                openRemotePlaylist(context, p);
              },
            ),
        ];
        final shown = songs.length + grid.length;

        final items = <Widget>[
          SizedBox(height: dp(12)),
          for (final t in songs)
            Padding(
              key: ValueKey('song-${t.id}'),
              padding: const EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
              child: _songRow(t, songSubtitle(t), () => play(t)),
            ),
          if (songs.isNotEmpty && grid.isNotEmpty) SizedBox(height: dp(20)),
          ...searchGridRows(grid),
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

/// What the results hold so far, kept for the whole search so later updates only ever
/// add at the end: nothing already on screen moves.
class _Placed {
  final tracks = newTrackList();
  final albums = newAlbumList();
  final artists = newArtistList();
  final playlists = <String, Playlist>{};
  final remote = <String, RemotePlaylist>{};
}

/// A song row in the results: swipe to queue or like, hold for its menu with "Select", and
/// the picked songs go to the tray (Download, Add to playlist, Add to queue).
Widget _songRow(Track t, String subtitle, VoidCallback onPlay) =>
    SwipeSongRow(track: t, child: BrowseTrackRow(track: t, subtitle: subtitle, onPlay: onPlay));

/// A song row's second line: just the artists. A version tag that is part of the song
/// (Slowed, Live, Original Demo Version ...) follows after a dot. No match reasons, no "Song".
String songSubtitle(Track t) {
  final tag = versionLabel(t.title);
  return tag == 'Version' ? t.artistDisplay : '${t.artistDisplay} · $tag';
}
