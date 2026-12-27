/// A list of songs with a cover: album, playlist, mix, Liked Songs, Downloads.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../../mobile/browse/actions.dart';
import '../../mobile/browse/async_view.dart';
import '../../mobile/browse/features/home_extras.dart' show homeExtrasBackendProvider, smartRulesProvider, smartTracksProvider;
import '../../mobile/browse/features/genre_chips.dart' show commonGenres;
import '../../mobile/browse/features/mood_mix.dart' show playGeneratedMix;
import '../../mobile/browse/features/smart_playlist_page.dart' show openEditSmartPlaylist;
import '../../mobile/browse/feature_providers.dart' show playlistOriginProvider;
import '../../mobile/browse/helpers.dart';
import '../../mobile/browse/nav.dart';
import '../../mobile/browse/origin_line.dart' show relativeTime, sourceName;
import '../../mobile/browse/pages/collection_page.dart' show askMoveToFolder;
import '../../mobile/browse/pages/edit_playlist_page.dart';
import '../../mobile/browse/pages/playlist/cover_picker.dart';
import '../../mobile/browse/playlist_cover.dart';
import '../../mobile/browse/providers.dart';
import '../../mobile/extras/edit/edit_sheet.dart' show showEditAlbum;
import '../../mobile/extras/share/share.dart';
import '../../mobile/moments/common.dart' show saveAsPlaylist;
import '../../mobile/playing/playing_backend.dart' show playingBackendProvider;
import '../../mobile/browse/feature_providers.dart' show playlistCoverUrlsProvider;
import '../pc_data.dart';
import '../pc_dialogs.dart';
import '../pc_icons.dart';
import '../../../design/desktop/pc_kit.dart';
import '../pc_nav.dart';
import '../pc_pins.dart';
import '../pc_song_extras.dart';
import '../pc_songs.dart';
import 'pc_library.dart';
import 'pc_page.dart';
import 'pc_search.dart';

class PcCollection extends ConsumerStatefulWidget {
  const PcCollection({
    super.key,
    required this.kind,
    required this.title,
    required this.tracks,
    required this.ctx,
    required this.cover,
    this.by,
    this.onBy,
    this.detail,
    this.description,
    this.actions = const [],
    this.menu = const [],
    this.onRemove,
    this.removeText = 'Remove from playlist',
    this.album = false,
    this.added,
    this.empty,
    this.after = const [],
    this.art,
    this.paint,
  });

  /// The picture the page takes its colour from, and the painted cover without one.
  final String? art;
  final Gradient? paint;

  /// "Album", "Playlist".
  final String kind;
  final String title;
  final List<Track> tracks;
  final PlayContext ctx;
  final Widget Function(double size) cover;

  /// The artist, with where clicking them goes.
  final String? by;
  final VoidCallback? onBy;

  /// The year.
  final String? detail;
  final String? description;
  final List<Widget> actions;
  final List<PcMenuItem?> menu;
  final ValueChanged<List<Track>>? onRemove;
  final String removeText;
  final bool album;

  /// When each song was added, by its id.
  final Map<String, int>? added;
  final Widget? empty;
  final List<Widget> after;

  @override
  ConsumerState<PcCollection> createState() => _PcCollectionState();
}

class _PcCollectionState extends ConsumerState<PcCollection> {
  final _filter = TextEditingController();
  final _filterFocus = FocusNode();
  PcSort _sort = PcSort.none;
  bool _down = false;
  int _chosen = 0;

  @override
  void dispose() {
    _filter.dispose();
    _filterFocus.dispose();
    super.dispose();
  }

  /// Name order, then the other way round, then the list's own order.
  void _sortBy(PcSort s) => setState(() {
    if (_sort != s) {
      _sort = s;
      _down = false;
    } else if (!_down) {
      _down = true;
    } else {
      _sort = PcSort.none;
      _down = false;
    }
  });

  void _play(List<Track> shown, {Track? start, bool shuffle = false}) {
    // A sorted or filtered list plays as you see it.
    final asIs = _sort == PcSort.none && _filter.text.trim().isEmpty;
    if (asIs) {
      playCollection(context, ref, tracks: widget.tracks, ctx: widget.ctx, start: start, shuffle: shuffle);
    } else {
      final saved = ref.read(downloadedIdsProvider).value ?? const <String>{};
      final can = [for (final t in shown) if (trackPlayable(t, saved, ref.read(isOfflineProvider))) t];
      if (can.isEmpty) return;
      final at = start == null ? 0 : can.indexWhere((t) => t.id == start.id);
      ref.read(browseDataProvider).playTracks([for (final t in can) t.id], at < 0 ? 0 : at, widget.ctx, shuffle).catchError((Object _) {
        if (mounted) showSereneMessage(context, "Couldn't play ${widget.title}.");
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    final shown = arrangeSongs(w.tracks, filter: _filter.text, sort: _sort, down: _down, added: w.added ?? const {});
    final length = w.tracks.fold<int>(0, (n, t) => n + (t.durationMs ?? 0));
    final has = w.tracks.isNotEmpty;
    final facts = [?w.detail, songsLabel(w.tracks.length), if (length > 0) formatLength(length)].join(' · ');

    final on = ref.watch(isPlayingProvider) && _from(ref.watch(playingContextProvider));
    return PcPage(
      wash: true,
      slivers: [
        SliverToBoxAdapter(
          child: PcHead(
            cover: w.cover,
            kind: w.kind,
            title: w.title,
            under: [
              if (w.description?.trim().isNotEmpty ?? false) ...[
                Text(w.description!.trim(), maxLines: 2, overflow: TextOverflow.ellipsis, style: PcType.row.copyWith(color: SereneColors.ink80)),
                SizedBox(height: px(8)),
              ],
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: px(6),
                children: [
                  if (w.by != null) ...[
                    PcTap(
                      onTap: w.onBy,
                      link: true,
                      hover: SereneColors.transparent,
                      builder: (context, active, _) => Text(w.by!, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.rowStrong.copyWith(decoration: active && w.onBy != null ? TextDecoration.underline : null)),
                      child: const SizedBox.shrink(),
                    ),
                    ExcludeSemantics(child: Text('·', style: PcType.row.copyWith(color: SereneColors.ink80))),
                  ],
                  _Facts(facts, [for (final t in w.tracks) t]),
                ],
              ),
            ],
          ),
        ),
        SliverPersistentHeader(
          pinned: true,
          delegate: PcActions(
            title: w.title,
            // Playing from here: the button is that music's own Pause.
            play: PcPlay(name: on ? 'Pause' : 'Play', playing: on, onTap: !has ? null : on ? () => ref.read(playingBackendProvider).playPause() : () => _play(shown)),
            actions: [
              PcIcon(SereneIcons.shuffle, name: 'Shuffle', size: 40, glyph: 22, color: SereneColors.ink80, onTap: has ? () => _play(shown, shuffle: true) : null),
              ...w.actions,
              if (w.menu.isNotEmpty) Builder(builder: (context) => PcIcon(SereneIcons.moreHorizontal, name: 'More', size: 40, glyph: 22, color: SereneColors.ink80, onTap: () => showPcMenuUnder(context, w.menu))),
            ],
            end: [
              if (_chosen > 1) Padding(padding: EdgeInsets.only(right: px(14)), child: Semantics(liveRegion: true, child: Text('$_chosen selected', style: PcType.meta))),
              if (!w.album && w.tracks.length > 8) PcField(controller: _filter, focus: _filterFocus, hint: 'Filter', icon: PcIcons.filter, width: px(180), onChanged: (_) => setState(() {})),
            ],
          ),
        ),
        if (!has)
          SliverToBoxAdapter(child: w.empty ?? const PcEmpty('No songs here', 'This list is empty.'))
        else if (shown.isEmpty)
          SliverToBoxAdapter(
            child: PcEmpty('Nothing matches “${_filter.text.trim()}”', 'Songs are matched by title, artist and album.', action: 'Clear filter', onAction: () => setState(_filter.clear)),
          )
        else
          PcSongs(
            tracks: shown,
            showAlbum: !w.album,
            showCover: !w.album,
            showArtist: !w.album || w.tracks.any((t) => t.artistDisplay != w.by),
            added: w.added,
            onChosen: (n) => setState(() => _chosen = n),
            sort: _sort,
            sortDown: _down,
            onSort: _sortBy,
            onRemove: w.onRemove,
            removeText: w.removeText,
            playlistId: w.onRemove != null && w.ctx.contextType == ContextType.playlist ? w.ctx.contextId : null,
            onPlay: (t) => _play(shown, start: t),
          ),
        ...w.after,
      ],
      );
  }

  bool _from(PlayContext? c) => c != null && c.contextType == widget.ctx.contextType && (c.contextId ?? '') == (widget.ctx.contextId ?? '') && c.title == widget.ctx.title;
}

/// "13 songs, 47 min. Downloaded to this PC."
class _Facts extends ConsumerWidget {
  const _Facts(this.text, this.tracks);
  final String text;
  final List<Track> tracks;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final online = tracks.where((t) => !t.isLocal);
    final n = online.where((t) => saved.contains(t.id)).length;
    final here = tracks.isNotEmpty && n == online.length;
    return Text(
      here
          ? online.isEmpty
                ? '$text. On this PC.'
                : '$text. Downloaded to this PC.'
          : n > 0
          ? '$text. $n downloaded.'
          : text,
      style: PcType.row.copyWith(color: SereneColors.ink80),
    );
  }
}

/// Loading, failing and missing, the same for every page here.
class PcAsync<T> extends StatelessWidget {
  const PcAsync({super.key, required this.value, required this.what, required this.onRetry, required this.builder});
  final AsyncValue<T> value;

  /// "this album".
  final String what;
  final VoidCallback onRetry;
  final Widget Function(T data) builder;
  @override
  Widget build(BuildContext context) => value.hasValue
      ? builder(value.requireValue)
      : ColoredBox(
          color: PcColors.content,
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, px(24), PcSize.gutter, 0),
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: px(560)),
                child: SereneAsyncView<T>(value: value, onRetry: onRetry, failedLabel: 'Couldn’t load $what · Try again', builder: builder),
              ),
            ),
          ),
        );
}

class PcAlbum extends ConsumerStatefulWidget {
  const PcAlbum(this.id, {super.key});
  final String id;
  @override
  ConsumerState<PcAlbum> createState() => _PcAlbumState();
}

class _PcAlbumState extends ConsumerState<PcAlbum> {
  bool? _saved;

  Future<void> _save(Album a, bool save) async {
    setState(() => _saved = save);
    try {
      await ref.read(browseDataProvider).setAlbumSaved(a.id, save);
      ref.invalidate(libraryProvider);
    } catch (_) {
      if (!mounted) return;
      setState(() => _saved = !save);
      showSereneMessage(context, "Couldn't update your library.");
    }
  }

  @override
  Widget build(BuildContext context) => PcAsync<AlbumPage?>(
    value: ref.watch(albumPageProvider(widget.id)),
    what: 'this album',
    onRetry: () => ref.invalidate(albumPageProvider(widget.id)),
    builder: (p) {
      if (p == null) return const PcPage(slivers: [SliverToBoxAdapter(child: PcEmpty('Album not found', 'It may no longer be available.'))]);
      final a = p.album;
      final saved = _saved ?? p.saved;
      final artist = a.artists.firstOrNull;
      return PcCollection(
        kind: switch (a.albumType) {
          AlbumType.single => 'Single',
          AlbumType.ep => 'EP',
          AlbumType.compilation => 'Compilation',
          _ => 'Album',
        },
        title: a.title,
        by: a.artistDisplay,
        onBy: artist == null ? null : () => openArtist(context, artist.artistId, name: artist.name),
        detail: (a.releaseDate?.length ?? 0) >= 4 ? a.releaseDate!.substring(0, 4) : null,
        tracks: p.tracks,
        album: true,
        ctx: PlayContext(contextType: ContextType.album, contextId: a.id, title: a.title),
        art: a.artworkUrl,
        cover: (s) => CoverArt(image: imageForSize(context, a.artworkUrl, s * 2.7), gradient: coverFor(a.artworkUrl, a.id), size: s),
        actions: [
          PcIcon(saved ? PcIcons.liked : SereneIcons.heart, name: saved ? 'In your library' : 'Save', size: 40, glyph: 22, on: saved, color: SereneColors.ink80, onTap: () => _save(a, !saved)),
          _Download(p.tracks, (m) => ref.read(browseDataProvider).downloadAlbum(a.id, m)),
        ],
        menu: [
          PcMenuItem(SereneIcons.queueNext, 'Play next', () => ref.read(browseDataProvider).playNext([for (final t in p.tracks) t.id])),
          PcMenuItem(SereneIcons.queueAdd, 'Add to queue', () => ref.read(browseDataProvider).addToQueue([for (final t in p.tracks) t.id])),
          PcMenuItem(SereneIcons.plus, 'Add to playlist', () => showAddToPlaylist(context, ref, [for (final t in p.tracks) t.id])),
          if (!ref.read(isOfflineProvider)) PcMenuItem(SereneIcons.radioWaves, 'Start radio', () => playRadio(context, ref, RadioSeedKind.album, a.id)),
          PcMenuItem(SereneIcons.edit, 'Edit album info', () => showEditAlbum(context, ref, a)),
          PcMenuItem(SereneIcons.share, 'Share', () => showShareSheet(context, target: ShareTarget.album(a))),
          null,
          ...pinItems(context, ref, PinKind.album, a.id, a.title),
        ],
      );
    },
  );
}

class PcPlaylist extends ConsumerWidget {
  const PcPlaylist(this.id, {super.key});
  final String id;

  Future<void> _remove(BuildContext context, WidgetRef ref, Playlist pl, List<Track> songs) async {
    final data = ref.read(browseDataProvider);
    try {
      final items = await data.playlistItems(pl.id);
      final gone = {for (final t in songs) t.id};
      final out = [for (final i in items) if (gone.contains(i.track.id)) i];
      if (out.isEmpty) return;
      await data.removePlaylistItems([for (final i in out) i.id]);
      refreshBrowse(ref);
      if (!context.mounted) return;
      showSereneMessage(
        context,
        songs.length == 1 ? 'Removed ${songs.first.title}' : 'Removed ${songsLabel(songs.length)}',
        action: 'Undo',
        onAction: () async {
          await data.addToPlaylist(pl.id, [for (final i in out) i.track.id]);
          refreshBrowse(ref);
        },
      );
    } catch (_) {
      if (context.mounted) showSereneMessage(context, "Couldn't change ${pl.name}.");
    }
  }

  Future<void> _add(BuildContext context, WidgetRef ref, Playlist pl) async {
    final songs = await pickSongs(context, into: pl.name);
    if (songs.isEmpty || !context.mounted) return;
    await addSongsTo(context, ref, pl, songs);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(playlistProvider(id));
    final t = ref.watch(playlistTracksProvider(id));
    final rules = ref.watch(smartRulesProvider(id)).value;
    final smart = rules != null;
    final origin = ref.watch(playlistOriginProvider(id)).value;
    final added = {for (final i in ref.watch(playlistItemsProvider(id)).value ?? const <PlaylistItem>[]) i.track.id: i.addedAt.toInt()};
    final AsyncValue<(Playlist?, List<Track>)> both = p.hasError
        ? AsyncError(p.error!, StackTrace.empty)
        : t.hasError
        ? AsyncError(t.error!, StackTrace.empty)
        : p.hasValue && t.hasValue
        ? AsyncData((p.value, (smart ? ref.watch(smartTracksProvider(id)).value : null) ?? t.requireValue))
        : const AsyncLoading();
    return PcAsync(
      value: both,
      what: 'this playlist',
      onRetry: () {
        ref.invalidate(playlistProvider(id));
        ref.invalidate(playlistTracksProvider(id));
      },
      builder: (v) {
        final (pl, tracks) = v;
        if (pl == null) return const PcPage(slivers: [SliverToBoxAdapter(child: PcEmpty('Playlist not found', 'It may have been deleted.'))]);
        return PcCollection(
          kind: smart ? 'Smart playlist' : 'Playlist',
          title: pl.name,
          description: pl.description,
          detail: origin == null ? null : 'From ${sourceName(origin.url, origin.pluginId)}, updated ${relativeTime(DateTime.now(), origin.lastUpdatedMs.toInt())}',
          tracks: tracks,
          ctx: PlayContext(contextType: ContextType.playlist, contextId: pl.id, title: pl.name),
          art: (pl.coverUrl?.trim().isNotEmpty ?? false) ? pl.coverUrl!.trim() : ref.watch(playlistCoverUrlsProvider(pl.id)).value?.firstOrNull,
          paint: namedCover(pl.coverUrl?.trim()) ?? gradientFor(pl.id),
          cover: (s) => PlaylistCover(id: pl.id, coverUrl: pl.coverUrl, size: s),
          onRemove: smart ? null : (songs) => _remove(context, ref, pl, songs),
          added: smart ? null : added,
          actions: [
            if (smart) PcButton('Change rules', icon: PcIcons.filter, quiet: true, onTap: () => openEditSmartPlaylist(context, pl.id)),
            if (!smart) PcButton('Add songs', icon: SereneIcons.plus, quiet: true, onTap: () => _add(context, ref, pl)),
            _Download(tracks, (m) => ref.read(browseDataProvider).downloadPlaylist(pl.id, m)),
          ],
          menu: [
            PcMenuItem(SereneIcons.edit, 'Rename', () => renamePlaylist(context, ref, pl)),
            ...playlistMenu(context, ref, pl, leave: true),
          ],
          empty: PcEmpty('No songs yet', smart ? 'No song in your library fits its rules yet.' : 'Drag songs here from any list, or right-click a song and choose Add to playlist.', action: 'Find songs', onAction: () => ref.read(pcNavProvider).open(const PcSearch())),
        );
      },
    );
  }
}

Future<void> renamePlaylist(BuildContext context, WidgetRef ref, Playlist pl) async {
  final name = await askName(context, title: 'Rename playlist', action: 'Rename', initial: pl.name);
  if (name == null || name == pl.name) return;
  try {
    await ref.read(browseDataProvider).updatePlaylist(pl.id, name: name);
    refreshBrowse(ref);
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't rename ${pl.name}.");
  }
}

/// What you can do with a playlist, from its page and from the sidebar.
List<PcMenuItem?> playlistMenu(BuildContext context, WidgetRef ref, Playlist pl, {bool leave = false}) => [
  if (!leave) PcMenuItem(SereneIcons.playOutline, 'Play', () async {
    final tracks = await ref.read(browseDataProvider).playlistTracks(pl.id);
    if (context.mounted) await playCollection(context, ref, tracks: tracks, ctx: PlayContext(contextType: ContextType.playlist, contextId: pl.id, title: pl.name));
  }),
  if (!leave) PcMenuItem(SereneIcons.edit, 'Rename', () => renamePlaylist(context, ref, pl)),
  PcMenuItem(SereneIcons.dragHandle, 'Edit order and details', () => pushFocused<void>(context, EditPlaylistPage(pl.id))),
  PcMenuItem(SereneIcons.disc, 'Change cover', () => showCoverPicker(context, playlistId: pl.id, current: pl.coverUrl)),
  PcMenuItem(SereneIcons.folder, 'Move to folder', () => askMoveToFolder(context, ref, pl)),
  PcMenuItem(SereneIcons.share, 'Share', () => showShareSheet(context, target: ShareTarget.playlist(pl))),
  null,
  ...pinItems(context, ref, PinKind.playlist, pl.id, pl.name),
  null,
  PcMenuItem(SereneIcons.trash, 'Delete', () => confirmDeletePlaylist(context, ref, pl, onDeleted: leave ? () => Navigator.of(context).maybePop() : null)),
];

class PcMix extends ConsumerWidget {
  const PcMix(this.id, {super.key});
  final String id;

  Future<void> _genre(BuildContext context, WidgetRef ref, String genre) async {
    try {
      final list = await ref.read(homeExtrasBackendProvider).genreMix(genre);
      if (context.mounted) await playGeneratedMix(context, ref, list, '$genre mix', emptyText: 'Not enough $genre songs yet.');
    } catch (_) {
      if (context.mounted) showSereneMessage(context, "Couldn't make that mix.");
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) => PcAsync<Mix?>(
    value: ref.watch(mixProvider(id)),
    what: 'this mix',
    onRetry: () => ref.invalidate(mixProvider(id)),
    builder: (m) => m == null
        ? const PcPage(slivers: [SliverToBoxAdapter(child: PcEmpty('Mix not found', 'Mixes change every day. The new ones are on Home.'))])
        : PcCollection(
            kind: 'Mix',
            title: m.title,
            description: m.subtitle,
            tracks: m.tracks,
            ctx: PlayContext(contextType: ContextType.mix, contextId: m.id, title: m.title),
            art: m.artworkUrls.firstOrNull,
            cover: (s) => CoverArt(image: imageForSize(context, m.artworkUrls.firstOrNull, s * 2.7), gradient: coverFor(m.artworkUrls.firstOrNull, m.id), size: s),
            actions: [
              PcButton('Save as playlist', icon: SereneIcons.plus, quiet: true, onTap: m.tracks.isEmpty ? null : () => saveAsPlaylist(context, ref, m.tracks, m.title)),
              _Download(m.tracks, (x) => ref.read(browseDataProvider).downloadTracks([for (final t in m.tracks) t.id], x)),
            ],
            after: [
              if (commonGenres(m.tracks) case final genres when genres.isNotEmpty) ...[
                const SliverToBoxAdapter(child: PcSection('Mix from one genre')),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
                    child: Wrap(spacing: px(8), runSpacing: px(8), children: [for (final g in genres) PcButton(g, onTap: () => _genre(context, ref, g))]),
                  ),
                ),
              ],
            ],
          ),
  );
}

/// A playlist found on a source, not in your library yet.
class PcRemote extends ConsumerStatefulWidget {
  const PcRemote(this.playlist, {super.key});
  final RemotePlaylist playlist;
  @override
  ConsumerState<PcRemote> createState() => _PcRemoteState();
}

class _PcRemoteState extends ConsumerState<PcRemote> {
  bool _saved = false;

  Future<void> _save() async {
    setState(() => _saved = true);
    try {
      await ref.read(browseDataProvider).saveRemotePlaylist(widget.playlist);
      refreshBrowse(ref);
      if (mounted) showSereneMessage(context, 'Saved ${widget.playlist.title} to your library');
    } catch (_) {
      if (!mounted) return;
      setState(() => _saved = false);
      showSereneMessage(context, "Couldn't save ${widget.playlist.title}.");
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.playlist;
    return PcCollection(
      kind: 'Playlist',
      title: p.title,
      by: p.owner,
      description: p.description,
      tracks: p.tracks,
      ctx: PlayContext(contextType: ContextType.search, title: p.title),
      art: p.artworkUrl,
      cover: (s) => CoverArt(image: imageForSize(context, p.artworkUrl, s * 2.7), gradient: coverFor(p.artworkUrl, p.providerRef), size: s),
      actions: [
        PcButton(_saved ? 'In your library' : 'Save to library', icon: _saved ? SereneIcons.check : SereneIcons.plus, quiet: true, onTap: _saved ? null : _save),
        _Download(p.tracks, (m) => ref.read(browseDataProvider).downloadTracks([for (final t in p.tracks) t.id], m)),
      ],
    );
  }
}

/// Saves a whole list on this PC, and says so once all of it is here.
class _Download extends ConsumerWidget {
  static void _none() {}
  const _Download(this.tracks, this.run);
  final List<Track> tracks;
  final Future<DownloadRequestOutcome> Function(bool allowMobile) run;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(downloadedIdsProvider).value ?? const <String>{};
    final all = tracks.isNotEmpty && tracks.every((t) => t.isLocal || saved.contains(t.id));
    return all
        ? const PcIcon(SereneIcons.check, name: 'Downloaded', size: 40, glyph: 22, onTap: _none)
        : PcIcon(SereneIcons.download, name: 'Download', size: 40, glyph: 22, color: SereneColors.ink80, onTap: tracks.isEmpty ? null : () => runDownload(context, ref, run));
  }
}

class PcLiked extends ConsumerWidget {
  const PcLiked({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => PcAsync<List<Track>>(
    value: ref.watch(likedTracksProvider),
    what: 'Liked Songs',
    onRetry: () => ref.invalidate(likedTracksProvider),
    builder: (tracks) => PcCollection(
      kind: 'Playlist',
      title: 'Liked Songs',
      tracks: tracks,
      added: ref.watch(pcLikedAtProvider).value,
      ctx: const PlayContext(contextType: ContextType.liked, title: 'Liked Songs'),
      paint: SereneCovers.liked,
      cover: (s) => CoverArt(gradient: SereneCovers.liked, icon: PcIcons.liked, iconSize: s * 0.32, size: s),
      removeText: 'Remove from Liked Songs',
      actions: [_Download(tracks, (m) => ref.read(browseDataProvider).downloadTracks([for (final t in tracks) t.id], m))],
      empty: PcEmpty('No liked songs yet', 'Click the heart beside a song, or press Ctrl+L while it plays, to keep it here.', action: 'Find songs', onAction: () => ref.read(pcNavProvider).open(const PcSearch())),
    ),
  );
}

class PcDownloads extends ConsumerWidget {
  const PcDownloads({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) => PcAsync<List<Track>>(
    value: ref.watch(downloadedTracksProvider),
    what: 'your downloads',
    onRetry: () => ref.invalidate(downloadedTracksProvider),
    builder: (tracks) => PcCollection(
      kind: 'On this PC',
      title: 'Downloads',
      tracks: tracks,
      ctx: const PlayContext(contextType: ContextType.other, title: 'Downloads'),
      paint: SereneCovers.artist,
      cover: (s) => CoverArt(gradient: SereneCovers.artist, icon: SereneIcons.downloadedArrow, iconSize: s * 0.3, size: s),
      empty: PcEmpty('Nothing downloaded', 'Downloaded songs play without internet. Use the arrow on any album or playlist.', action: 'Open your library', onAction: () => ref.read(pcNavProvider).open(const PcLibrary())),
    ),
  );
}
