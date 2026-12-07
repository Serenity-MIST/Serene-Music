/// "Other versions" row on Search: the label of a version ("Slowed", "Live") for a song's subtitle.
library;

import '../../../../../core/bridge/bridge.dart';
import '../../data.dart';

/// The words in brackets or after a dash that name the version, capitalised:
/// "Song (Slowed + Reverb)" -> "Slowed + Reverb". "Version" when none is found.
String versionLabel(String title) {
  final m = RegExp(r'[(\[]([^)\]]*)[)\]]|\s[-–—]\s(.*)$').allMatches(title);
  for (final x in m) {
    final s = (x.group(1) ?? x.group(2) ?? '').trim();
    if (s.isNotEmpty && otherVersionPattern.hasMatch(s)) return s[0].toUpperCase() + s.substring(1);
  }
  return 'Version';
}

/// The word for a kind of version from the core.
String kindLabel(VersionKind k) => switch (k) {
  VersionKind.remix => 'Remix',
  VersionKind.live => 'Live',
  VersionKind.slowed => 'Slowed',
  VersionKind.spedUp => 'Sped up',
  VersionKind.cover => 'Cover',
  VersionKind.acoustic => 'Acoustic',
  VersionKind.other => 'Version',
};

/// One row of "Other versions": the song and its label ("Remix").
typedef VersionRow = ({Track track, String label});

/// The core's versions first, then the title-split ones, without duplicates
/// (by id, and without the song itself), at most [limit] rows.
List<VersionRow> mergeVersions(
  List<TrackVersion> fromCore,
  List<Track> fromTitles, {
  String? exceptId,
  bool Function(Track)? keep,
  int limit = 5,
}) {
  final seen = <String>{?exceptId};
  final rows = <VersionRow>[];
  void add(Track t, String label) {
    if (rows.length >= limit || !seen.add(t.id)) return;
    if (keep != null && !keep(t)) return;
    rows.add((track: t, label: label));
  }

  for (final v in fromCore) {
    add(v.track, kindLabel(v.versionKind));
  }
  for (final t in fromTitles) {
    add(t, versionLabel(t.title));
  }
  return rows;
}
