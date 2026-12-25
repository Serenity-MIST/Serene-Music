/// "Your year in music": the last 12 months of listening, fetched once for the story,
/// plus the small pure functions that turn it into cards and the song each card plays.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/library_changes_provider.dart';
import 'you_backend.dart';

/// Now minus 365 days up to now (unix ms), as a custom stats period.
api.StatsPeriod yearInMusicPeriod(DateTime now) => api.StatsPeriod(
  kind: api.StatsPeriodKind.custom,
  from: now.subtract(const Duration(days: 365)).millisecondsSinceEpoch,
  to: now.millisecondsSinceEpoch,
);

/// Everything the story needs. All phones are already one total (see `typeBreakdownText`).
class YearInMusic {
  const YearInMusic({required this.summary, required this.tracks, required this.genres, this.allTime = false});

  /// The whole history ("Wrapped" for all time) instead of the last 12 months.
  final bool allTime;
  String get title => allTime ? 'Your music, all time' : 'Your year in music';
  String get span => allTime ? 'Everything you have played' : 'The last 12 months';
  final api.StatsSummary summary;

  /// Most played songs, longest list first (up to 200).
  final List<api.TopTrack> tracks;

  /// Most played genres (up to 200).
  final List<api.TopGenre> genres;

  int get plays => summary.totals.plays;
  List<api.TopArtist> get artists => summary.topArtists;
  int get bestStreakDays => bestStreakInPeriod(summary.streaks, summary.period) ?? 0;
}

const _listLimit = 200;

/// The story's data; `true` covers all time.
final yearInMusicProvider = FutureProvider.autoDispose.family<YearInMusic, bool>((ref, allTime) async {
  ref.watch(playsChangedProvider);
  ref.watch(libraryChangedProvider);
  final b = ref.watch(youBackendProvider);
  final now = DateTime.now();
  final period = allTime
      ? api.StatsPeriod(kind: api.StatsPeriodKind.custom, from: 0, to: now.millisecondsSinceEpoch)
      : yearInMusicPeriod(now);
  final summary = await b.statsSummary(period);
  final tracks = await b.topTracks(period, limit: _listLimit);
  final genres = await b.topGenres(period, limit: _listLimit);
  return YearInMusic(
    summary: summary,
    tracks: tracks.isEmpty ? summary.topTracks : tracks,
    genres: genres.isEmpty ? summary.topGenres : genres,
    allTime: allTime,
  );
});

/// The release year of [t] (first 4 characters of its date), or null when there is none.
int? releaseYearOf(api.Track t) {
  final d = t.releaseDate;
  if (d == null || d.length < 4) return null;
  final y = int.tryParse(d.substring(0, 4));
  return (y == null || y < 1000) ? null : y;
}

/// Fewest songs with a release year before a listening age means anything.
const minTracksForAge = 5;

/// The decade the period's songs came from, by plays. Null with fewer than
/// [minTracksForAge] songs that have a release year.
api.ListeningAge? listeningAgeFromTracks(List<api.TopTrack> tracks) {
  final dated = <(int year, int plays)>[
    for (final t in tracks)
      if (releaseYearOf(t.track) != null && t.plays > 0) (releaseYearOf(t.track)!, t.plays),
  ];
  if (dated.length < minTracksForAge) return null;
  final byDecade = <int, int>{};
  var total = 0;
  for (final (y, p) in dated) {
    byDecade[y ~/ 10 * 10] = (byDecade[y ~/ 10 * 10] ?? 0) + p;
    total += p;
  }
  if (total == 0) return null;
  final decades = byDecade.keys.toList()..sort();
  // Peak: most plays; the later decade wins a tie.
  final peak = decades.reduce((a, b) => byDecade[b]! >= byDecade[a]! ? b : a);
  // Median year: the song-year at half of all plays.
  final sorted = [...dated]..sort((a, b) => a.$1.compareTo(b.$1));
  var run = 0;
  var median = sorted.last.$1;
  for (final (y, p) in sorted) {
    run += p;
    if (run * 2 >= total) {
      median = y;
      break;
    }
  }
  return api.ListeningAge(
    peakDecade: peak,
    medianReleaseYear: median,
    shareByDecade: [for (final d in decades) api.DecadeShare(decade: d, share: byDecade[d]! / total)],
  );
}

/// How many different genres were played (names compared without case).
int genresCount(List<api.TopGenre> genres) => {
  for (final g in genres)
    if (g.name.trim().isNotEmpty) g.name.trim().toLowerCase(),
}.length;

/// The artist's most played song in the period (tracks come most played first), else null.
api.Track? clipForArtist(List<api.TopTrack> tracks, String artistId) {
  for (final t in tracks) {
    if (t.track.artists.any((a) => a.artistId == artistId)) return t.track;
  }
  return null;
}

/// The most played song with [genre] (any case), else null.
api.Track? clipForGenre(List<api.TopTrack> tracks, String genre) {
  final g = genre.trim().toLowerCase();
  for (final t in tracks) {
    if (t.track.genres.any((x) => x.trim().toLowerCase() == g)) return t.track;
  }
  return null;
}

/// The most played song released in [decade] (e.g. 1990), else null.
api.Track? clipForDecade(List<api.TopTrack> tracks, int decade) {
  for (final t in tracks) {
    final y = releaseYearOf(t.track);
    if (y != null && y ~/ 10 * 10 == decade) return t.track;
  }
  return null;
}

/// The second most played song ("#2"), or the first when there is only one.
api.Track? clipForTopFive(List<api.TopTrack> tracks) => tracks.isEmpty ? null : (tracks.length > 1 ? tracks[1] : tracks.first).track;

/// The longest streak's length, only when that streak ended inside [p] (its `longestEnd` is a
/// "YYYY-MM-DD" day); otherwise null, so a streak from years ago is never shown as this year's.
int? bestStreakInPeriod(api.Streaks s, api.StatsPeriod p) {
  final from = p.from, to = p.to;
  final end = DateTime.tryParse(s.longestEnd ?? '');
  if (s.longestDays <= 0 || end == null || from == null || to == null) return null;
  final dayStart = DateTime(end.year, end.month, end.day).millisecondsSinceEpoch;
  final dayEnd = DateTime(end.year, end.month, end.day + 1).millisecondsSinceEpoch;
  return (dayEnd > from && dayStart <= to) ? s.longestDays : null;
}
