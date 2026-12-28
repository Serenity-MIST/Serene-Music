/// Text colours for a coloured Home card, picked from the card colour so the words can be
/// read: WCAG contrast of at least 4.5 : 1 (light text on a dark card, dark text on a light
/// one). A mid-tone card that suits neither is darkened until the light text reads.
library;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

import '../../../../../core/bridge/bridge.dart' show Album, Mix;
import '../../../../../diagnostics/app_log.dart';
import '../../helpers.dart' show normaliseImageUrl;
import '../search/merge.dart' show albumKey;
import 'package:serene_music/design/theme/skin.dart';

const double minCardContrast = 4.5;

/// WCAG contrast ratio of two opaque colours.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

class CardColors {
  const CardColors({required this.card, required this.title, required this.sub});
  final Color card;
  final Color title;

  /// The second line: a touch softer than [title], still at least 4.5 : 1 on [card].
  final Color sub;
}

CardColors cardColorsFor(Color tint) {
  final skin = Skin.now;
  if (skin != null && skin.light) tint = Color.lerp(tint, skin.card, 0.72)!;
  // Always these two: the card is painted from a cover, whatever the theme.
  const light = Color(0xFFF4F1EA);
  const dark = Color(0xFF0B0D10);
  var card = Color.fromARGB(255, (tint.r * 255).round(), (tint.g * 255).round(), (tint.b * 255).round());
  for (var i = 0; i < 12; i++) {
    final onLight = contrastRatio(light, card);
    final onDark = contrastRatio(dark, card);
    final best = onLight >= onDark ? light : dark;
    final ratio = onLight >= onDark ? onLight : onDark;
    if (ratio >= minCardContrast) return _withSub(card, best);
    card = Color.lerp(card, const Color(0xFF000000), 0.1)!;
  }
  return _withSub(card, light);
}

CardColors _withSub(Color card, Color text) {
  final soft = Color.lerp(text, card, 0.18)!;
  return CardColors(card: card, title: text, sub: contrastRatio(soft, card) >= minCardContrast ? soft : text);
}

/// A cover link as the same picture is compared: normalised, no query or fragment, no size
/// suffix in the file name (a link that differs only by size or tracking is the same cover).
String coverIdentity(String url) {
  var u = normaliseImageUrl(url) ?? url.trim();
  final cut = u.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) u = u.substring(0, cut);
  return u.replaceAll(RegExp(r'/\d{2,4}x\d{2,4}(bb|sr)?(?=\.|/|$)'), '/size').replaceAll(RegExp(r'[-_]\d{2,4}x\d{2,4}(?=\.)'), '');
}

/// Covers for every visible mix, in one pass, with no two the same: a mix whose first cover is
/// already shown uses its next candidate (its other covers, then its songs' covers); only when
/// it has no other does it keep the same one. Keyed by mix id. Covers are compared by
/// [coverIdentity], not by the raw link.
Map<String, String?> distinctMixCovers(List<({String id, List<String> covers})> mixes, {String Function(String url)? identity}) {
  final idOf = identity ?? coverIdentity;
  final used = <String>{};
  final out = <String, String?>{};
  for (final m in mixes) {
    final real = [for (final c in m.covers) if (c.trim().isNotEmpty) c];
    String? pick;
    for (final c in real) {
      if (!used.contains(idOf(c))) {
        pick = c;
        break;
      }
    }
    pick ??= real.firstOrNull;
    if (pick != null) used.add(idOf(pick));
    out[m.id] = pick;
  }
  return out;
}

/// The candidates of a mix: its own covers, then its songs' covers (so a mix with one cover
/// can still change).
List<String> mixCoverCandidates(Mix m) => [
      ...m.artworkUrls,
      for (final t in m.tracks)
        if (t.artworkUrl != null) t.artworkUrl!,
    ];

/// The merge key of an album as Search and Home merge it (normalised title + artist, "(Deluxe)"
/// and "- Single" dropped), so two rows of one album have one key.
String albumKeyOf(String title, String artist) => albumKey(Album(id: '', title: title, artists: const [], artistDisplay: artist, genres: const []));

/// cover link (normalised) -> the album key it belongs to, read from the mixes' songs (a mix
/// only gives bare cover links; its songs say which album each picture is from) and albums.
Map<String, String> coverAlbumKeys(List<Mix> mixes) {
  final out = <String, String>{};
  String norm(String u) => normaliseImageUrl(u) ?? u.trim();
  for (final m in mixes) {
    for (final t in m.tracks) {
      final u = t.artworkUrl;
      final title = t.albumTitle;
      if (u == null || u.trim().isEmpty || title == null || title.isEmpty) continue;
      out.putIfAbsent(norm(u), () => albumKeyOf(title, t.artists.isEmpty ? t.artistDisplay : t.artists.first.name));
    }
    for (final a in m.albums) {
      final u = a.artworkUrl;
      if (u == null || u.trim().isEmpty) continue;
      out.putIfAbsent(norm(u), () => albumKey(a));
    }
  }
  return out;
}

/// What each mix shows, one pass over every mix given: a cover's identity is its album's key
/// when the album is known, else [coverIdentity]. Each choice is written once per session to
/// the app log: `home mix cover: MIX TITLE -> ALBUM KEY URL`.
Map<String, String?> chooseMixCovers(List<Mix> mixes) {
  final keys = coverAlbumKeys(mixes);
  String identity(String url) => keys[normaliseImageUrl(url) ?? url.trim()] ?? coverIdentity(url);
  final out = distinctMixCovers([for (final m in mixes) (id: m.id, covers: mixCoverCandidates(m))], identity: identity);
  for (final m in mixes) {
    final url = out[m.id];
    if (url == null) continue;
    if (_loggedCovers.add('${m.id}|$url')) mixCoverLogSink('home mix cover: ${m.title} -> ${identity(url)} $url');
  }
  return out;
}

final _loggedCovers = <String>{};

@visibleForTesting
void resetMixCoverLog() => _loggedCovers.clear();

/// Where the mix cover choices are written. Tests swap it.
@visibleForTesting
void Function(String line) mixCoverLogSink = (line) => AppLog.line('home', line);
