/// Small shared helpers for Browse screens.
library;

import 'package:flutter/rendering.dart' show ScrollCacheExtent;
import 'package:flutter/widgets.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/images/cover_image.dart';
import '../../../design/design.dart';

/// Network image for http(s) urls, file image for local paths, else null
/// (the design widgets then show their gradient placeholder).
ImageProvider? imageFor(String? url) {
  final u = normaliseImageUrl(url);
  if (u == null && url != null && url.trim().isNotEmpty && !url.startsWith(namedCoverPrefix)) noteNoCover('a link that is no picture (${url.trim().split(':').first})');
  return u == null ? null : sereneCoverImage(u);
}

/// The link to actually load for [url], or null when it is not a picture link (empty,
/// a painted `cover://` name, anything else). Real links come out loadable on Android:
/// - trimmed (a stray space or newline made a good link look like nothing);
/// - `//host/x` gets `https:`; plain `http://` becomes `https://` (Android blocks cleartext
///   traffic and the app does not allow it, so an http cover never loaded);
/// - spaces and other unsafe characters are percent-encoded;
/// - `file://` links and absolute paths are left alone.
String? normaliseImageUrl(String? url) {
  var u = url?.trim();
  if (u == null || u.isEmpty) return null;
  if (u.startsWith('//')) u = 'https:$u';
  if (u.startsWith('file://') || u.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(u)) return u;
  if (u.length >= 7 && u.substring(0, 7).toLowerCase() == 'http://') u = 'https://${u.substring(7)}';
  if (!(u.length >= 8 && u.substring(0, 8).toLowerCase() == 'https://')) return null; // includes cover:// (painted covers)
  if (RegExp(r'[\s<>"^`|\\]').hasMatch(u)) {
    try {
      u = Uri.encodeFull(u);
    } catch (_) {
      return null;
    }
  }
  return u;
}

/// Prefix for a made-up mockup cover in an artwork url: `cover://lowTide` (same as the Playing screens).
/// Fake data and demo content use it; [imageFor] returns null for it.
const namedCoverPrefix = 'cover://';

/// The made-up cover named by [artworkUrl], if it is a `cover://` url.
Gradient? namedCover(String? artworkUrl) {
  if (artworkUrl == null || !artworkUrl.startsWith(namedCoverPrefix)) return null;
  return switch (artworkUrl.substring(namedCoverPrefix.length)) {
    'lowTide' => SereneCovers.lowTide,
    'lantern' => SereneCovers.lantern,
    'north' => SereneCovers.north,
    'bloom' => SereneCovers.bloom,
    'dust' => SereneCovers.dust,
    'liked' => SereneCovers.liked,
    'ember' => SereneCovers.ember,
    'mist' => SereneCovers.mist,
    'artist' => SereneCovers.artist,
    _ => null,
  };
}

/// Placeholder cover for an item: its named mockup cover, else a stable
/// made-up gradient from its id. Use with [imageFor] for real art.
Gradient coverFor(String? artworkUrl, String? id) {
  if (id != null && (artworkUrl == null || artworkUrl.trim().isEmpty)) noteNoCover(id);
  return namedCover(artworkUrl) ?? gradientFor(id);
}

/// A stable made-up gradient for an id, used when there is no cover. The hash
/// is FNV-1a, which is the same on every run (String.hashCode is not
/// guaranteed to be). Pass a name when the id may change between visits.
Gradient gradientFor(String? id) {
  final all = SereneCovers.all;
  if (id == null || id.isEmpty) return all.first;
  return all[stableHash(id) % all.length];
}

/// FNV-1a over the string's UTF-16 code units: the same on every run.
int stableHash(String s) {
  var h = 0x811c9dc5;
  for (final c in s.codeUnits) {
    h = ((h ^ c) * 0x01000193) & 0xffffffff;
  }
  return h;
}

/// Stand-in cover for a named thing (artist, album): stable even when its id
/// changes between visits (provider results get fresh ids).
Gradient coverForNamed(String? artworkUrl, String name, String? id) =>
    namedCover(artworkUrl) ?? gradientFor(name.trim().isEmpty ? id : name.trim().toLowerCase());

/// Tint colour for the page background, taken from the gradient's dark end.
Color tintFor(Gradient g) {
  if (g is LinearGradient && g.colors.isNotEmpty) return g.colors.first;
  return SereneColors.tint;
}

/// A song can play offline when it is downloaded or a local file.
bool trackPlayable(Track t, Set<String> downloaded, bool offline) =>
    !offline || t.isLocal || downloaded.contains(t.id);

String formatDuration(int? ms) {
  if (ms == null || ms <= 0) return '';
  final s = ms ~/ 1000;
  return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
}

/// "2 h 14 min" / "38 min".
String formatLength(int ms) {
  final min = ms ~/ 60000;
  if (min >= 60) return '${min ~/ 60} h ${min % 60} min';
  return '$min min';
}

String songsLabel(int n) => n == 1 ? '1 song' : '$n songs';

/// Context types the core can resolve itself through `playContext`.
bool isCoreContext(ContextType t) =>
    t == ContextType.album ||
    t == ContextType.playlist ||
    t == ContextType.artist ||
    t == ContextType.liked ||
    t == ContextType.mix;

/// Like [imageFor], but decoded at about [logical] dp (times the screen's pixel
/// ratio) instead of full size. Use for covers drawn small (rows, circles).
ImageProvider? imageForSize(BuildContext context, String? url, double logical) {
  final img = imageFor(url);
  if (img == null) return null;
  final px = (dp(logical) * MediaQuery.devicePixelRatioOf(context)).round();
  return ResizeImage.resizeIfNeeded(px, null, img);
}

/// How far past the screen a long list builds its rows ahead of the scroll (U3). The default is
/// about 250 px, which a quick fling crosses in a few frames: rows were still being built when
/// they scrolled in, so the area showed the bare background until the scroll slowed. Rows now
/// get built one and a half screens ahead, in frames that have time to spare.
ScrollCacheExtent browseCacheExtent(BuildContext context) => const ScrollCacheExtent.viewport(1.5);
