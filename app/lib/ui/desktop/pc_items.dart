/// Turns albums, artists, playlists and mixes into tiles for the shelves.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../mobile/browse/actions.dart';
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/playlist_cover.dart';
import '../mobile/browse/providers.dart';
import '../mobile/moments/common.dart' show saveAsPlaylist;
import 'pages/pc_collection.dart' show playlistMenu;
import '../../design/desktop/pc_kit.dart';
import 'pc_tiles.dart';
import 'pc_icons.dart';
import 'pc_pins.dart';

class PcItems {
  PcItems(this.context, this.ref) : _from = ref.watch(playingContextProvider) {
    watchPins(ref);
  }
  final BuildContext context;
  final WidgetRef ref;
  final PlayContext? _from;

  bool _on(ContextType t, String id) => _from?.contextType == t && (t == ContextType.liked || _from?.contextId == id);

  void _play(ContextType type, String id, String title) => ref
      .read(browseDataProvider)
      .playContext(type, id, shuffle: false)
      .catchError((Object _) {
        if (context.mounted) showSereneMessage(context, "Couldn't play $title.");
      });

  Widget Function(double) _cover(String? url, Gradient g) => (s) => CoverArt(image: imageForSize(context, url, s * 2.7), gradient: g, size: s);

  PcTileData album(Album a, [String? note]) => PcTileData(
    title: a.title,
    subtitle: note == null ? a.artistDisplay : '${a.artistDisplay}, $note',
    cover: _cover(a.artworkUrl, coverFor(a.artworkUrl, a.id)),
    playing: _on(ContextType.album, a.id),
    onOpen: () => openAlbum(context, a.id),
    onPlay: () => _play(ContextType.album, a.id, a.title),
    onMenu: (at) => showPcMenu(context, at, [
      PcMenuItem(SereneIcons.playOutline, 'Play', () => _play(ContextType.album, a.id, a.title)),
      if (!ref.read(isOfflineProvider)) PcMenuItem(SereneIcons.radioWaves, 'Start radio', () => playRadio(context, ref, RadioSeedKind.album, a.id)),
      PcMenuItem(SereneIcons.download, 'Download', () => runDownload(context, ref, (m) => ref.read(browseDataProvider).downloadAlbum(a.id, m))),
      if (a.artists.isNotEmpty) PcMenuItem(SereneIcons.profile, 'Go to artist', () => openArtist(context, a.artists.first.artistId, name: a.artists.first.name)),
      null,
      ...pinItems(context, ref, PinKind.album, a.id, a.title),
    ]),
  );

  PcTileData artist(Artist a, [String? note]) => PcTileData(
    title: a.name,
    subtitle: note ?? 'Artist',
    cover: _cover(a.artworkUrl, coverForNamed(a.artworkUrl, a.name, a.id)),
    playing: _on(ContextType.artist, a.id),
    onOpen: () => openArtist(context, a.id, name: a.name),
    onPlay: a.id.isEmpty ? null : () => _play(ContextType.artist, a.id, a.name),
    onMenu: a.id.isEmpty
        ? null
        : (at) => showPcMenu(context, at, [
            PcMenuItem(SereneIcons.playOutline, 'Play', () => _play(ContextType.artist, a.id, a.name)),
            if (!ref.read(isOfflineProvider)) PcMenuItem(SereneIcons.radioWaves, 'Start radio', () => playRadio(context, ref, RadioSeedKind.artist, a.id)),
            null,
            ...pinItems(context, ref, PinKind.artist, a.id, a.name),
          ]),
  );

  PcTileData playlist(Playlist p) => PcTileData(
    title: p.name,
    subtitle: songsLabel(p.trackCount),
    cover: (s) => PlaylistCover(id: p.id, coverUrl: p.coverUrl, size: s),
    playing: _on(ContextType.playlist, p.id),
    onOpen: () => openPlaylist(context, p.id),
    onPlay: () => _play(ContextType.playlist, p.id, p.name),
    onMenu: (at) => showPcMenu(context, at, playlistMenu(context, ref, p)),
  );

  PcTileData mix(Mix m) => PcTileData(
    title: m.title,
    subtitle: m.subtitle ?? songsLabel(m.tracks.length),
    cover: _cover(m.artworkUrls.firstOrNull, coverFor(m.artworkUrls.firstOrNull, m.id)),
    playing: _on(ContextType.mix, m.id),
    onOpen: () => openMix(context, m.id),
    onPlay: () => _play(ContextType.mix, m.id, m.title),
    onMenu: (at) => showPcMenu(context, at, [
      PcMenuItem(SereneIcons.playOutline, 'Play', () => _play(ContextType.mix, m.id, m.title)),
      PcMenuItem(SereneIcons.plus, 'Save as playlist', () => saveAsPlaylist(context, ref, m.tracks, m.title)),
      PcMenuItem(SereneIcons.download, 'Download', () => runDownload(context, ref, (x) => ref.read(browseDataProvider).downloadTracks([for (final t in m.tracks) t.id], x))),
    ]),
  );

  PcTileData liked(int songs) => PcTileData(
    title: 'Liked Songs',
    subtitle: songsLabel(songs),
    cover: (s) => CoverArt(gradient: SereneCovers.liked, icon: PcIcons.liked, iconSize: s * 0.36, size: s),
    playing: _on(ContextType.liked, ''),
    onOpen: () => openContext(context, ContextType.liked, ''),
  );

  PcTileData recent(RecentItem r) => PcTileData(
    title: r.title,
    subtitle: r.subtitle ?? switch (r.contextType) {
      ContextType.album => 'Album',
      ContextType.artist => 'Artist',
      ContextType.mix => 'Mix',
      ContextType.radio => 'Radio',
      ContextType.search || ContextType.local || ContextType.other => 'Song',
      _ => 'Playlist',
    },
    cover: r.contextType == ContextType.liked
        ? (s) => CoverArt(gradient: SereneCovers.liked, icon: PcIcons.liked, iconSize: s * 0.36, size: s)
        : r.contextType == ContextType.playlist
        ? (s) => PlaylistCover(id: r.contextId, coverUrl: r.artworkUrl, size: s)
        : _cover(r.artworkUrl, r.contextType == ContextType.artist ? coverForNamed(r.artworkUrl, r.title, r.contextId) : coverFor(r.artworkUrl, r.contextId)),
    playing: _on(r.contextType, r.contextId),
    // Songs and radios have no page: they play.
    onOpen: () => openRecent(context, ref, r),
    onPlay: () => ref.read(browseDataProvider).playRecent(r).catchError((Object _) {
      if (context.mounted) showSereneMessage(context, "Couldn't play ${r.title}.");
    }),
  );

  PcTileData remote(RemotePlaylist p) => PcTileData(
    title: p.title,
    subtitle: p.owner ?? (p.trackCount == null ? 'Playlist' : songsLabel(p.trackCount!)),
    cover: _cover(p.artworkUrl, coverFor(p.artworkUrl, p.providerRef)),
    onOpen: () => openRemotePlaylist(context, p),
  );
}
