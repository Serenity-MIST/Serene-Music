/// Small shared helpers for Browse screens.
library;

import 'package:flutter/widgets.dart';

import '../../../core/bridge/bridge.dart';
import '../../../core/images/cover_image.dart';
import '../../../design/design.dart';

/// Network image for http(s) urls, file image for local paths, else null
/// (the design widgets then show their gradient placeholder).
ImageProvider? imageFor(String? url) {
  if (url == null || url.isEmpty) return null;
  if (url.startsWith('http') ||
      url.startsWith('file://') ||
      url.startsWith('/')) {
    return sereneCoverImage(url);
  }
  return null; // includes cover:// (painted covers)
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
Gradient coverFor(String? artworkUrl, String? id) => namedCover(artworkUrl) ?? gradientFor(id);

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
