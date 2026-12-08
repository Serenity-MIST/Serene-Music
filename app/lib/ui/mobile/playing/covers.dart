/// Colours the playing cover hands to the Playing screens: the tint fade,
/// the mini player pill and Calm mode's colour fields.
///
/// Made-up demo covers are named with `cover://<name>` artwork URLs (used by
/// the fake data in tests and screenshots); Low Tide's numbers are copied from
/// the concept video (`--np-bg`, `#mini-panel`, Calm `.op-blob`s).
library;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/painting.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/images/cover_image.dart' show sereneCoverImage;
import 'package:serene_music/core/bridge/bridge.dart' show Track;
import 'package:serene_music/design/design.dart';

class CoverLook {
  const CoverLook({
    required this.name,
    required this.gradient,
    required this.tint,
    required this.npBg,
    required this.panel,
    required this.calmBase,
    required this.calmBlobs,
  });

  final String name;
  final Gradient gradient;

  /// The painted cover (design system).
  SereneCover get cover => SereneCover.values.byName(name);

  /// `--tint`: the cover's dark tone.
  final Color tint;

  /// Now Playing background, top to bottom at stops 0, 42 %, 78 %.
  final List<Color> npBg;

  /// Mini player pill colour.
  final Color panel;

  /// Calm mode: ground colour and the five blurred fields
  /// (top-left, top-right, bottom-left, accent, small light).
  final Color calmBase;
  final List<Color> calmBlobs;

  LinearGradient get npGradient => LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: npBg,
        stops: const [0.0, 0.42, 0.78],
      );

  static CoverLook lerp(CoverLook a, CoverLook b, double t) => CoverLook(
        name: t < 0.5 ? a.name : b.name,
        gradient: t < 0.5 ? a.gradient : b.gradient,
        tint: Color.lerp(a.tint, b.tint, t)!,
        npBg: [for (var i = 0; i < 3; i++) Color.lerp(a.npBg[i], b.npBg[i], t)!],
        panel: Color.lerp(a.panel, b.panel, t)!,
        calmBase: Color.lerp(a.calmBase, b.calmBase, t)!,
        calmBlobs: [for (var i = 0; i < 5; i++) Color.lerp(a.calmBlobs[i], b.calmBlobs[i], t)!],
      );
}

Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t)!;

/// Look worked out from a tint and two highlight colours from the art.
CoverLook deriveLook(String name, Gradient gradient, Color hi, Color hi2) {
  final tint = SereneCover.values.byName(name).tint;
  return CoverLook(
      name: name,
      gradient: gradient,
      tint: tint,
      npBg: [_mix(tint, SereneColors.white, 0.07), _mix(tint, SereneColors.ground, 0.5), SereneColors.ground],
      panel: SereneColors.miniTint(tint),
      calmBase: _mix(tint, SereneColors.ground, 0.3),
      calmBlobs: [_mix(tint, SereneColors.white, 0.3), _mix(tint, SereneColors.white, 0.12), _mix(tint, SereneColors.ground, 0.55), hi, hi2],
    );
}

final Map<String, CoverLook> coverLooks = {
  'lowTide': const CoverLook(
    name: 'lowTide',
    gradient: SereneCovers.lowTide,
    tint: SereneColors.tint,
    npBg: [SereneColors.npTop, SereneColors.npMid, SereneColors.ground],
    panel: SereneColors.miniPlayerDefault,
    calmBase: SereneColors.calmBase,
    calmBlobs: [SereneColors.calmBlob1, SereneColors.calmBlob2, SereneColors.calmBlob3, SereneColors.amber, SereneColors.amberLight],
  ),
  'lantern': deriveLook('lantern', SereneCovers.lantern, SereneCover.lantern.accent, SereneCover.lantern.accent2),
  'north': deriveLook('north', SereneCovers.north, SereneCover.north.accent, SereneCover.north.accent2),
  'bloom': deriveLook('bloom', SereneCovers.bloom, SereneCover.bloom.accent, SereneCover.bloom.accent2),
  'dust': deriveLook('dust', SereneCovers.dust, SereneCover.dust.accent, SereneCover.dust.accent2),
  'liked': deriveLook('liked', SereneCovers.liked, SereneCover.liked.accent, SereneCover.liked.accent2),
  'ember': deriveLook('ember', SereneCovers.ember, SereneCover.ember.accent, SereneCover.ember.accent2),
  'mist': deriveLook('mist', SereneCovers.mist, SereneCover.mist.accent, SereneCover.mist.accent2),
  'artist': deriveLook('artist', SereneCovers.artist, SereneCover.artist.accent, SereneCover.artist.accent2),
};

const _order = ['lowTide', 'lantern', 'north', 'bloom', 'dust', 'liked', 'ember', 'mist', 'artist'];

/// `cover://lowTide` → `lowTide`; null for real artwork.
String? demoCoverName(Track t) {
  final u = t.artworkUrl;
  if (u == null || !u.startsWith('cover://')) return null;
  final n = u.substring('cover://'.length);
  return coverLooks.containsKey(n) ? n : null;
}

/// Look worked out from a real cover's colours (fix #17): the design
/// system's [sereneCoverColors] gives the dark tint and two light accents.
/// [name] picks the painted placeholder shown if the image itself fails.
CoverLook lookFromColors(String name, SereneCoverColors c) {
  final look = deriveLook(name, LinearGradient(colors: [c.accent, c.tint]), c.accent, c.accent2);
  final tint = c.tint;
  return CoverLook(
    name: name,
    gradient: look.gradient,
    tint: tint,
    npBg: [_mix(tint, SereneColors.white, 0.07), _mix(tint, SereneColors.ground, 0.5), SereneColors.ground],
    panel: SereneColors.miniTint(tint),
    calmBase: _mix(tint, SereneColors.ground, 0.3),
    calmBlobs: [_mix(tint, SereneColors.white, 0.3), _mix(tint, SereneColors.white, 0.12), _mix(tint, SereneColors.ground, 0.55), c.accent, c.accent2],
  );
}

final Map<String, CoverLook> _realLooks = {};
final Set<String> _reading = {};

/// Goes up by one each time a real cover's look is ready, so the Playing
/// screens can rebuild with it (see `coverLookReadyProvider`).
final coverLookReady = ValueNotifier<int>(0);

/// The look for a track: its demo cover, the colours of its real artwork
/// (read once in the background, Low Tide until then), or for a song with no
/// art a stable pick from its id.
CoverLook lookFor(Track? t) {
  if (t == null) return coverLooks['lowTide']!;
  final demo = demoCoverName(t);
  if (demo != null) return coverLooks[demo]!;
  final name = _order[t.id.hashCode.abs() % _order.length];
  final u = t.artworkUrl;
  if (u == null || u.isEmpty || u.startsWith('cover://')) return coverLooks[name]!;
  final real = _realLooks[u];
  if (real != null) return real;
  if (_reading.add(u)) {
    sereneCoverColors(sereneCoverImage(u)).then((c) {
      _realLooks[u] = lookFromColors(name, c);
      coverLookReady.value++;
    });
  }
  return coverLooks['lowTide']!;
}

/// Watch this to rebuild when a real cover's colours have been read.
final coverLookReadyProvider = Provider<int>((ref) {
  void bump() => ref.invalidateSelf();
  coverLookReady.addListener(bump);
  ref.onDispose(() => coverLookReady.removeListener(bump));
  return coverLookReady.value;
});

// ------------------------------------------------------- cover colours (Calm)

final Map<String, SereneCoverColors> _demoColors = {};

/// One stable [SereneCoverColors] per preset look (the `cover://` demo covers
/// and songs without art), so the ambience never gets a new object each build.
SereneCoverColors demoCoverColors(String lookName) => _demoColors.putIfAbsent(lookName, () {
      final l = coverLooks[lookName] ?? coverLooks['lowTide']!;
      return SereneCoverColors(tint: l.tint, accent: l.calmBlobs[3], accent2: l.calmBlobs[4]);
    });

final _realCoverColorsProvider = FutureProvider.family<SereneCoverColors, String>((ref, url) => sereneCoverColors(sereneCoverImage(url)));

/// The colours for a track's cover: read from the real artwork (cached per
/// image), the preset's for demo covers and songs without art, and the preset
/// again until a real cover has been read.
SereneCoverColors coverColorsFor(WidgetRef ref, Track? t) {
  if (t == null) return SereneCoverColors.fallback;
  final preset = demoCoverColors(lookFor(t).name);
  final u = t.artworkUrl;
  if (u == null || u.isEmpty || u.startsWith('cover://')) return preset;
  return ref.watch(_realCoverColorsProvider(u)).value ?? preset;
}
