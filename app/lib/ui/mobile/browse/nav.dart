/// Opening Browse pages. Pages push onto the nearest Navigator, which the
/// shell nests inside each tab so the mini player and nav stay visible.
library;

import 'package:flutter/material.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import 'pages/album_page.dart';
import 'pages/artist_page.dart';
import 'pages/collection_page.dart';
import 'pages/library_lists.dart';

/// Opens a Browse page inside the current tab. As in the concept video, the
/// tapped cover flies into the page header (CoverHero) over 0.8 s
/// (power2.inOut) while the old page dims out (0.3 s, power3.in) and the new
/// one fades in around the cover.
Future<T?> pushBrowse<T>(BuildContext context, Widget page) =>
    Navigator.of(context).push<T>(browseRoute<T>(page));

PageRouteBuilder<T> browseRoute<T>(Widget page) => PageRouteBuilder<T>(
      pageBuilder: (_, _, _) => page,
      transitionDuration: const Duration(milliseconds: 800),
      reverseTransitionDuration: SereneMotion.exit,
      transitionsBuilder: (_, a, s, child) => FadeTransition(
        opacity: CurvedAnimation(
          parent: a,
          curve: const Interval(0.15, 0.75, curve: SereneMotion.power2InOut),
          reverseCurve: SereneMotion.power3In,
        ),
        child: FadeTransition(
          opacity: Tween<double>(begin: 1, end: 0).animate(
            CurvedAnimation(parent: s, curve: const Interval(0, 0.375, curve: SereneMotion.power3In)),
          ),
          child: child,
        ),
      ),
    );

/// A focused page (Edit playlist, Import report): pushed over the whole app,
/// so the nav and mini player are hidden, with a back or close button.
Future<T?> pushFocused<T>(BuildContext context, Widget page) =>
    Navigator.of(context, rootNavigator: true).push<T>(browseRoute<T>(page));

void openAlbum(BuildContext c, String id) => pushBrowse(c, AlbumPageView(id));
void openArtist(BuildContext c, String id) =>
    pushBrowse(c, ArtistPageView(id));
void openPlaylist(BuildContext c, String id) =>
    pushBrowse(c, PlaylistPageView(id));
void openMix(BuildContext c, String id) => pushBrowse(c, MixPageView(id));
void openLiked(BuildContext c) => pushBrowse(c, const LikedSongsPage());
void openDownloaded(BuildContext c) =>
    pushBrowse(c, const DownloadedSongsPage());
void openFolder(BuildContext c, Folder f) => pushBrowse(c, FolderPage(f));
void openRemotePlaylist(BuildContext c, RemotePlaylist p) =>
    pushBrowse(c, RemotePlaylistPageView(p));

/// Open the page for a "recently played" style context.
void openContext(BuildContext c, ContextType type, String id) {
  switch (type) {
    case ContextType.album:
      openAlbum(c, id);
    case ContextType.playlist:
      openPlaylist(c, id);
    case ContextType.artist:
      openArtist(c, id);
    case ContextType.mix:
      openMix(c, id);
    case ContextType.liked:
      openLiked(c);
    default:
      break;
  }
}

/// Opens the artist of a song (fix #5): from a row, the mini player or Now
/// Playing. With several artists a small sheet asks which one. [root] pushes
/// over the whole app (use it from Now Playing, which sits above the tabs);
/// otherwise the page opens in the current tab, under the nav.
Future<void> openTrackArtist(BuildContext context, Track t, {bool root = false}) async {
  final artists = [
    for (final a in t.artists)
      if (a.artistId.isNotEmpty) a,
  ];
  if (artists.isEmpty) return;
  var id = artists.first.artistId;
  if (artists.length > 1) {
    final picked = await showSereneSheet<String>(
      context,
      builder: (c) => SheetScaffold(
        title: 'Go to artist',
        child: SettingsGroup(
          children: [
            for (final a in artists)
              NavRow(
                grouped: true,
                icon: SereneIcons.profile,
                title: a.name,
                onTap: () => Navigator.pop(c, a.artistId),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    id = picked;
  }
  if (!context.mounted) return;
  root ? pushFocused(context, ArtistPageView(id)) : openArtist(context, id);
}
