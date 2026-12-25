/// What a Library entry looks like: title, second line, cover, and where it opens.
library;

import 'package:flutter/material.dart';

import '../../../../../core/bridge/bridge.dart';
import '../../../../../design/design.dart';
import '../../helpers.dart';
import '../../nav.dart';

class LibraryItem {
  LibraryItem(this.e, {required this.offline, required this.ready, this.onPhone = const {}, this.folderCovers = const [], this.note});
  final LibraryEntry e;
  final bool offline;
  final Set<String> ready;

  /// Albums and artists with a downloaded song.
  final Set<String> onPhone;

  /// A second line that replaces the usual one ("3 of 12 saved").
  final String? note;

  /// For a folder: the playlists inside it (the first two covers are stacked).
  final List<Playlist> folderCovers;

  EntityType get type => switch (e.kind) {
    LibraryEntryKind.liked => EntityType.liked,
    LibraryEntryKind.playlist => EntityType.playlist,
    LibraryEntryKind.folder => EntityType.folder,
    LibraryEntryKind.album => EntityType.album,
    LibraryEntryKind.artist => EntityType.artist,
  };

  String get id => e.playlist?.id ?? e.folder?.id ?? e.album?.id ?? e.artist?.id ?? '';
  String get key => '${e.kind.name}:$id';
  bool get isFolder => e.kind == LibraryEntryKind.folder;
  bool get isLiked => e.kind == LibraryEntryKind.liked;

  String get title => switch (e.kind) {
    LibraryEntryKind.liked => 'Liked Songs',
    LibraryEntryKind.playlist => e.playlist?.name ?? 'Playlist',
    LibraryEntryKind.folder => e.folder?.name ?? 'Folder',
    LibraryEntryKind.album => e.album?.title ?? 'Album',
    LibraryEntryKind.artist => e.artist?.name ?? 'Artist',
  };

  String get subtitle => note ?? switch (e.kind) {
    LibraryEntryKind.liked => sereneCount(e.count, 'song'),
    LibraryEntryKind.playlist => 'Playlist · ${sereneCount(e.playlist?.trackCount ?? e.count, 'song')}',
    LibraryEntryKind.folder => 'Folder · ${e.count} ${e.count == 1 ? 'playlist' : 'playlists'}',
    LibraryEntryKind.album => 'Album · ${e.album?.artistDisplay ?? ''}',
    LibraryEntryKind.artist => 'Artist',
  };

  String? get artworkUrl => e.playlist?.coverUrl ?? e.album?.artworkUrl ?? e.artist?.artworkUrl;
  ImageProvider? get image => imageFor(artworkUrl);

  Gradient get gradient {
    if (isLiked) return SereneCovers.liked;
    if (e.kind == LibraryEntryKind.artist && artworkUrl == null) return SereneCovers.artist;
    return coverFor(artworkUrl, id);
  }

  /// True when [c] (the queue's context) is this entry: the playlist, album,
  /// artist or Liked Songs the music is playing from. Folders never are.
  bool isPlayingFrom(PlayContext? c) {
    if (c == null) return false;
    return switch (e.kind) {
      LibraryEntryKind.liked => c.contextType == ContextType.liked,
      LibraryEntryKind.playlist => c.contextType == ContextType.playlist && c.contextId == id,
      LibraryEntryKind.album => c.contextType == ContextType.album && c.contextId == id,
      LibraryEntryKind.artist => c.contextType == ContextType.artist && c.contextId == id,
      LibraryEntryKind.folder => false,
    };
  }

  bool get downloaded => e.kind == LibraryEntryKind.playlist && ready.contains(id);

  /// The hero id for covers that fly into a page (album, playlist, artist).
  String? get heroId => switch (e.kind) {
    LibraryEntryKind.playlist || LibraryEntryKind.album || LibraryEntryKind.artist => id,
    _ => null,
  };

  /// Offline, only liked songs, folders and playlists with a downloaded song are usable.
  bool get unavailable =>
      offline &&
      switch (e.kind) {
        LibraryEntryKind.playlist => !ready.contains(id),
        LibraryEntryKind.album || LibraryEntryKind.artist => !onPhone.contains(id),
        _ => false,
      };

  void open(BuildContext c) {
    switch (e.kind) {
      case LibraryEntryKind.liked:
        openLiked(c);
      case LibraryEntryKind.playlist:
        openPlaylist(c, id);
      case LibraryEntryKind.folder:
        if (e.folder != null) openFolder(c, e.folder!);
      case LibraryEntryKind.album:
        openAlbum(c, id);
      case LibraryEntryKind.artist:
        openArtist(c, id, name: title);
    }
  }
}
