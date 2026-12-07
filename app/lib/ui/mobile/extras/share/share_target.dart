/// What is being shared: enough to ask the core for links and to draw a card.
library;

import '../../../../core/bridge/bridge.dart'
    show Album, Artist, EntityType, Playlist, Track;

class ShareTarget {
  const ShareTarget({
    required this.type,
    required this.id,
    required this.title,
    this.artist,
    this.imageUrl,
  });

  ShareTarget.track(Track t)
    : this(
        type: EntityType.track,
        id: t.id,
        title: t.title,
        artist: t.artistDisplay,
        imageUrl: t.artworkUrl,
      );

  ShareTarget.album(Album a)
    : this(
        type: EntityType.album,
        id: a.id,
        title: a.title,
        artist: a.artistDisplay,
        imageUrl: a.artworkUrl,
      );

  ShareTarget.artist(Artist a)
    : this(
        type: EntityType.artist,
        id: a.id,
        title: a.name,
        imageUrl: a.artworkUrl,
      );

  ShareTarget.playlist(Playlist p)
    : this(
        type: EntityType.playlist,
        id: p.id,
        title: p.name,
        imageUrl: p.coverUrl,
      );

  final EntityType type;
  final String id;
  final String title;

  /// Artist line for songs and albums; null for artists and playlists.
  final String? artist;
  final String? imageUrl;

  /// "Song", "Album", "Artist" or "Playlist".
  String get kindLabel => switch (type) {
    EntityType.track => 'Song',
    EntityType.album => 'Album',
    EntityType.artist => 'Artist',
    EntityType.playlist => 'Playlist',
    _ => 'Music',
  };

  /// Plain text used when there are no links: "Title by Artist".
  String get fallbackText {
    final a = artist;
    return a == null || a.isEmpty ? title : '$title by $a';
  }
}
