/// A list of songs with a cover: album, playlist, mix, Liked Songs, Downloads.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import '../../mobile/browse/actions.dart';
import '../../mobile/browse/async_view.dart';
import '../../mobile/browse/features/home_extras.dart' show smartRulesProvider, smartTracksProvider;
import '../../mobile/browse/helpers.dart';
import '../../mobile/browse/nav.dart';
import '../../mobile/browse/pages/collection_page.dart' show askMoveToFolder, confirmDeletePlaylist;
import '../../mobile/browse/pages/edit_playlist_page.dart';
import '../../mobile/browse/pages/playlist/cover_picker.dart';
import '../../mobile/browse/playlist_cover.dart';
import '../../mobile/browse/providers.dart';
import '../../mobile/extras/share/share.dart';
import '../../mobile/playing/covers.dart';
import '../pc_kit.dart';
import '../pc_nav.dart';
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
    this.removeText = 'Remove from this playlist',
    this.album = false,
    this.empty,
    this.after = const [],
  });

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
    ref.watch(coverLookReadyProvider);
    final w = widget;
    final shown = arrangeSongs(w.tracks, filter: _filter.text, sort: _sort, down: _down);
    final length = w.tracks.fold<int>(0, (n, t) => n + (t.durationMs ?? 0));
    final tint = SereneColors.tintTopColor(lookFor(w.tracks.firstOrNull).tint);
    final facts = [?w.detail, songsLabel(w.tracks.length), if (length > 0) formatLength(length)].join(', ');
    final has = w.tracks.isNotEmpty;

    return PcPage(
      tint: tint,
      slivers: [
        SliverToBoxAdapter(
          child: DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [tint, SereneColors.ground])),
            child: Padding(
              padding: EdgeInsets.fromLTRB(PcSize.gutter, px(68), PcSize.gutter, px(24)),
              child: LayoutBuilder(
                builder: (context, box) {
                  final size = box.maxWidth < px(640) ? px(140) : px(208);
                  return Row(
                    children: [
                      w.cover(size),
                      SizedBox(width: px(28)),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(w.kind, style: PcType.meta.copyWith(color: SereneColors.ink80)),
                            SizedBox(height: px(4)),
                            Semantics(header: true, child: Text(w.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: w.title.length > 26 ? PcType.page : PcType.hero)),
                            if (w.description?.trim().isNotEmpty ?? false) ...[
                              SizedBox(height: px(6)),
                              Text(w.description!.trim(), maxLines: 2, overflow: TextOverflow.ellipsis, style: PcType.row.copyWith(color: SereneColors.ink80)),
                            ],
                            SizedBox(height: px(8)),
                            if (w.by != null)
                              Transform.translate(
                                offset: Offset(-px(8), 0),
                                child: PcTap(
                                  onTap: w.onBy,
                                  child: Padding(padding: EdgeInsets.symmetric(horizontal: px(8), vertical: px(3)), child: Text(w.by!, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.rowStrong)),
                                ),
                              ),
                            Text(facts, style: PcType.meta.copyWith(color: SereneColors.ink80)),
                          ],
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, 0, PcSize.gutter, px(18)),
            child: Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: px(8),
                    runSpacing: px(8),
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      PcButton('Play', icon: SereneIcons.play, strong: true, onTap: has ? () => _play(shown) : null),
                      PcButton('Shuffle', icon: SereneIcons.shuffle, onTap: has ? () => _play(shown, shuffle: true) : null),
                      ...w.actions,
                      if (w.menu.isNotEmpty)
                        Builder(
                          builder: (context) => PcIcon(SereneIcons.moreHorizontal, name: 'More', onTap: () {
                            final box = context.findRenderObject()! as RenderBox;
                            showPcMenu(context, box.localToGlobal(Offset(0, box.size.height)), w.menu);
                          }),
                        ),
                    ],
                  ),
                ),
                if (!w.album && w.tracks.length > 8) PcField(controller: _filter, focus: _filterFocus, hint: 'Filter', width: px(190), onChanged: (_) => setState(() {})),
              ],
            ),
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
            albumArtist: w.album ? w.by : null,
            sort: _sort,
            sortDown: _down,
            onSort: w.album ? null : _sortBy,
            onRemove: w.onRemove,
            removeText: w.removeText,
            onPlay: (t) => _play(shown, start: t),
          ),
        ...w.after,
      ],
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
          color: SereneColors.ground,
          child: Padding(
            padding: EdgeInsets.fromLTRB(PcSize.gutter, px(76), PcSize.gutter, 0),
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
        cover: (s) => CoverArt(image: imageForSize(context, a.artworkUrl, s * 2.7), gradient: coverFor(a.artworkUrl, a.id), size: s, shadow: true),
        actions: [
          PcIcon(saved ? SereneIcons.heartFilled : SereneIcons.heart, name: saved ? 'Remove from your library' : 'Save to your library', on: saved, onTap: () => _save(a, !saved)),
          PcIcon(SereneIcons.download, name: 'Download', onTap: () => runDownload(context, ref, (m) => ref.read(browseDataProvider).downloadAlbum(a.id, m))),
        ],
        menu: [
          PcMenuItem(SereneIcons.queueNext, 'Play next', () => ref.read(browseDataProvider).playNext([for (final t in p.tracks) t.id])),
          PcMenuItem(SereneIcons.queueAdd, 'Add to queue', () => ref.read(browseDataProvider).addToQueue([for (final t in p.tracks) t.id])),
          PcMenuItem(SereneIcons.plus, 'Add to playlist', () => showAddToPlaylist(context, ref, [for (final t in p.tracks) t.id])),
          PcMenuItem(SereneIcons.share, 'Share', () => showShareSheet(context, target: ShareTarget.album(a))),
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

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(playlistProvider(id));
    final t = ref.watch(playlistTracksProvider(id));
    final rules = ref.watch(smartRulesProvider(id)).value;
    final smart = rules != null;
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
          tracks: tracks,
          ctx: PlayContext(contextType: ContextType.playlist, contextId: pl.id, title: pl.name),
          cover: (s) => PlaylistCover(id: pl.id, coverUrl: pl.coverUrl, size: s, shadow: true),
          onRemove: smart ? null : (songs) => _remove(context, ref, pl, songs),
          actions: [PcIcon(SereneIcons.download, name: 'Download', onTap: tracks.isEmpty ? null : () => runDownload(context, ref, (m) => ref.read(browseDataProvider).downloadPlaylist(pl.id, m)))],
          menu: playlistMenu(context, ref, pl, leave: true),
          empty: PcEmpty('No songs yet', smart ? 'No song in your library fits its rules yet.' : 'Drag songs here from any list, or right-click a song and choose Add to playlist.', action: 'Find songs', onAction: () => ref.read(pcNavProvider).open(const PcSearch())),
        );
      },
    );
  }
}

/// What you can do with a playlist, from its page and from the sidebar.
List<PcMenuItem?> playlistMenu(BuildContext context, WidgetRef ref, Playlist pl, {bool leave = false}) => [
  if (!leave) PcMenuItem(SereneIcons.playOutline, 'Play', () async {
    final tracks = await ref.read(browseDataProvider).playlistTracks(pl.id);
    if (context.mounted) await playCollection(context, ref, tracks: tracks, ctx: PlayContext(contextType: ContextType.playlist, contextId: pl.id, title: pl.name));
  }),
  PcMenuItem(SereneIcons.edit, 'Rename', () async {
    final name = await promptName(context, title: 'Rename playlist', action: 'Rename', initial: pl.name);
    if (name == null || name.isEmpty || name == pl.name) return;
    try {
      await ref.read(browseDataProvider).updatePlaylist(pl.id, name: name);
      refreshBrowse(ref);
    } catch (_) {
      if (context.mounted) showSereneMessage(context, "Couldn't rename ${pl.name}.");
    }
  }),
  PcMenuItem(SereneIcons.dragHandle, 'Edit order and details', () => pushFocused<void>(context, EditPlaylistPage(pl.id))),
  PcMenuItem(SereneIcons.disc, 'Change cover', () => showCoverPicker(context, playlistId: pl.id, current: pl.coverUrl)),
  PcMenuItem(SereneIcons.folder, 'Move to folder', () => askMoveToFolder(context, ref, pl)),
  PcMenuItem(SereneIcons.share, 'Share', () => showShareSheet(context, target: ShareTarget.playlist(pl))),
  null,
  PcMenuItem(SereneIcons.trash, 'Delete', () => confirmDeletePlaylist(context, ref, pl, leave: leave)),
];

class PcMix extends ConsumerWidget {
  const PcMix(this.id, {super.key});
  final String id;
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
            cover: (s) => CoverArt(image: imageForSize(context, m.artworkUrls.firstOrNull, s * 2.7), gradient: coverFor(m.artworkUrls.firstOrNull, m.id), size: s, shadow: true),
            actions: [PcIcon(SereneIcons.download, name: 'Download', onTap: () => runDownload(context, ref, (x) => ref.read(browseDataProvider).downloadTracks([for (final t in m.tracks) t.id], x)))],
          ),
  );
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
      ctx: const PlayContext(contextType: ContextType.liked, title: 'Liked Songs'),
      cover: (s) => CoverArt(gradient: SereneCovers.liked, icon: SereneIcons.heartFilled, iconSize: s * 0.32, size: s, shadow: true),
      removeText: 'Remove from Liked Songs',
      actions: [PcIcon(SereneIcons.download, name: 'Download', onTap: tracks.isEmpty ? null : () => runDownload(context, ref, (m) => ref.read(browseDataProvider).downloadTracks([for (final t in tracks) t.id], m)))],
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
      cover: (s) => CoverArt(color: SereneColors.surface2, icon: SereneIcons.downloadedArrow, iconSize: s * 0.3, size: s, shadow: true),
      empty: PcEmpty('Nothing downloaded', 'Downloaded songs play without internet. Use the arrow on any album or playlist.', action: 'Open your library', onAction: () => ref.read(pcNavProvider).open(const PcLibrary())),
    ),
  );
}
