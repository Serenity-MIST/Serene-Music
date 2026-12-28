/// Opening Browse pages. Pages push onto the nearest Navigator, which the
/// shell nests inside each tab so the mini player and nav stay visible.
library;

import 'package:flutter/material.dart';

import '../../../core/bridge/bridge.dart';
import '../../../design/design.dart';
import 'motion/browse_route.dart';
import 'pages/album_page.dart';
import 'pages/artist_page.dart';
import 'pages/collection_page.dart';
import 'pages/library_lists.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/design/theme/effects.dart';

/// The PC app shows pages its own way: it sets this, and every page the shared code
/// opens goes through it. Null on a phone.
Future<Object?> Function(Widget page)? desktopPush;

/// Opens [page] on a PC; null on a phone, where the caller pushes it itself.
Future<T?>? pushOnDesktop<T>(Widget page) => desktopPush?.call(page).then((v) => v is T ? v : null);

/// Opens a Browse page inside the current tab. As in the concept video, the
/// tapped cover flies into the page header (CoverHero) over 0.8 s
/// (power2.inOut) while the old page dims out (0.3 s, power3.in) and the new
/// one fades in around the cover.
Future<T?> pushBrowse<T>(BuildContext context, Widget page) =>
    pushOnDesktop<T>(page) ?? _push<T>(context, page);

Future<T?> _push<T>(BuildContext context, Widget page) {
  ThemeEffects.instance.came(ThemeCue.page);
  return Navigator.of(context).push<T>(browseRoute<T>(page));
}

PageRouteBuilder<T> browseRoute<T>(Widget page) => SereneBrowseRoute<T>(page);

/// A focused page (Edit playlist, Import report): pushed over the whole app,
/// so the nav and mini player are hidden, with a back or close button.
Future<T?> pushFocused<T>(BuildContext context, Widget page) =>
    pushOnDesktop<T>(page) ?? Navigator.of(context, rootNavigator: true).push<T>(browseRoute<T>(page));

void openAlbum(BuildContext c, String id) => pushBrowse(c, AlbumPageView(id));
void openArtist(BuildContext c, String id, {String name = ''}) =>
    pushBrowse(c, ArtistPageView(id, name: name));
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
      if (a.artistId.isNotEmpty || a.name.trim().isNotEmpty) a,
  ];
  if (artists.isEmpty) return;
  var pick = artists.first;
  if (artists.length > 1) {
    final picked = await showSereneSheet<ArtistCredit>(
      context,
      builder: (c) => SheetScaffold(
        title: 'Go to artist',
        scrollable: true,
        child: SettingsGroup(
          children: [
            for (final a in artists)
              NavRow(
                grouped: true,
                icon: SereneIcons.profile,
                title: a.name,
                onTap: () => Navigator.pop(c, a),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    pick = picked;
  }
  if (!context.mounted) return;
  root
      ? pushFocused(context, ArtistPageView(pick.artistId, name: pick.name))
      : openArtist(context, pick.artistId, name: pick.name);
}
