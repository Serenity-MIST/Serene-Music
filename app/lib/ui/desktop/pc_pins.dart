/// Pins: up to six things on Home, and as many as you like at the top of the
/// library. The menus of playlists, albums and artists use these.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../design/design.dart';
import '../../design/desktop/pc_kit.dart';
import '../mobile/browse/data.dart' show LibraryQuery;
import '../mobile/browse/features/home_extras.dart';
import '../mobile/browse/features/pins.dart' show isPinned, togglePin;
import '../mobile/browse/helpers.dart';
import '../mobile/browse/nav.dart';
import '../mobile/browse/playlist_cover.dart';
import '../mobile/browse/providers.dart';
import 'pc_tiles.dart';

const _all = LibraryQuery(LibrarySort.recent, LibraryFilter.all);

/// Loads what the menus need to know, which can't wait once they are open.
void watchPins(WidgetRef ref) {
  ref.watch(homePinsProvider);
  ref.watch(libraryProvider(_all));
}

/// "Pin to Home" and "Pin in Library", or the way back.
List<PcMenuItem> pinItems(BuildContext context, WidgetRef ref, PinKind kind, String id, String name) {
  final type = switch (kind) {
    PinKind.playlist => EntityType.playlist,
    PinKind.album => EntityType.album,
    PinKind.artist => EntityType.artist,
    PinKind.song => EntityType.track,
  };
  final v = ref.read(libraryProvider(_all)).value;
  String idOf(LibraryEntry e) => e.playlist?.id ?? e.album?.id ?? e.artist?.id ?? '';
  final onTop = v?.pinned.any((e) => idOf(e) == id) ?? false;
  final inLibrary = onTop || (v?.items.any((e) => idOf(e) == id) ?? false);
  final home = isPinned(ref, kind, id);
  return [
    PcMenuItem(home ? SereneIcons.pinFilled : SereneIcons.pin, home ? 'Unpin from Home' : 'Pin to Home', () => togglePin(context, ref, kind, id)),
    if (inLibrary)
      PcMenuItem(onTop ? SereneIcons.pinFilled : SereneIcons.pin, onTop ? 'Unpin from Library' : 'Pin to top of Library', () async {
        final data = ref.read(browseDataProvider);
        try {
          await (onTop ? data.unpin(type, id) : data.pin(type, id));
          ref.invalidate(libraryProvider);
        } catch (_) {
          if (context.mounted) showSereneMessage(context, onTop ? "Couldn't unpin $name." : "Couldn't pin $name.");
        }
      }),
  ];
}

/// The tiles of what is pinned to Home.
List<PcTileData> pinTiles(BuildContext context, WidgetRef ref, List<HomePin> pins) {
  Future<void> change(Future<void> Function(HomeExtrasBackend b) run) async {
    try {
      await run(ref.read(homeExtrasBackendProvider));
      ref.invalidate(homePinsProvider);
    } catch (_) {
      if (context.mounted) showSereneMessage(context, "Couldn't change your pins.");
    }
  }

  void swap(int i, int j) => change((b) {
    final order = [for (final q in pins) HomePinRef(kind: q.kind, id: q.id)];
    final t = order[i];
    order[i] = order[j];
    order[j] = t;
    return b.reorder(order);
  });

  Future<void> play(HomePin p) async {
    final data = ref.read(browseDataProvider);
    try {
      switch (p.kind) {
        case PinKind.song:
          await data.playTracks([p.id], 0, null, false);
        case PinKind.playlist:
          await data.playContext(ContextType.playlist, p.id, shuffle: false);
        case PinKind.album:
          await data.playContext(ContextType.album, p.id, shuffle: false);
        case PinKind.artist:
          await data.playContext(ContextType.artist, p.id, shuffle: false);
      }
    } catch (_) {
      if (context.mounted) showSereneMessage(context, "Couldn't play ${p.title}.");
    }
  }

  return [
    for (final (i, p) in pins.indexed)
      PcTileData(
        title: p.title,
        subtitle: p.subtitle,
        cover: p.kind == PinKind.playlist
            ? (s) => PlaylistCover(id: p.id, coverUrl: p.artworkUrl, size: s)
            : (s) => CoverArt(image: imageForSize(context, p.artworkUrl, s * 2.7), gradient: p.kind == PinKind.artist ? coverForNamed(p.artworkUrl, p.title, p.id) : coverFor(p.artworkUrl, p.id), size: s),
        onOpen: () => switch (p.kind) {
          PinKind.playlist => openPlaylist(context, p.id),
          PinKind.album => openAlbum(context, p.id),
          PinKind.artist => openArtist(context, p.id, name: p.title),
          PinKind.song => play(p),
        },
        onPlay: () => play(p),
        onMenu: (at) => showPcMenu(context, at, [
          PcMenuItem(SereneIcons.playOutline, 'Play', () => play(p)),
          null,
          PcMenuItem(null, 'Move left', i == 0 ? null : () => swap(i, i - 1)),
          PcMenuItem(null, 'Move right', i == pins.length - 1 ? null : () => swap(i, i + 1)),
          PcMenuItem(SereneIcons.pinFilled, 'Unpin from Home', () => change((b) => b.unpin(p.kind, p.id))),
        ]),
      ),
  ];
}
