/// What the PC pages ask for beyond the shared providers.
library;

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../core/device/device_links.dart' show appLog;
import '../../core/state/library_changes_provider.dart' show playsChangedProvider;
import '../mobile/browse/data.dart' show LibraryQuery;
import '../mobile/browse/providers.dart';
import '../mobile/you/you_backend.dart';

/// The last plays, newest first.
final pcPlaysProvider = FutureProvider<List<PlayEntry>>((ref) {
  ref.watch(playsChangedProvider);
  return ref.watch(youBackendProvider).recentPlays(limit: 200);
});

/// When a list or album was last played, by its id. Only what was played lately is in it.
final pcLastPlayedProvider = FutureProvider<Map<String, int>>((ref) async {
  ref.watch(playsChangedProvider);
  try {
    final data = ref.watch(browseDataProvider);
    return {for (final r in await data.recentlyPlayed(60)) r.contextType == ContextType.liked ? 'liked' : r.contextId: r.lastPlayedAt.toInt()};
  } catch (_) {
    return const {};
  }
});

/// An album left partway: [next] is the song to go on from.
class PcUnfinished {
  const PcUnfinished(this.page, this.next);
  final AlbumPage page;
  final int next;
}

/// Where a listener got to in [album]: the song after the last one they heard, or
/// null when they have not started it or have reached the end. [plays] is newest first.
int? nextInAlbum(List<Track> album, List<(String title, String artist)> plays) {
  if (album.length < 4) return null;
  final at = {for (final (i, t) in album.indexed) '${t.title}|${t.artistDisplay}'.toLowerCase(): i};
  for (final (title, artist) in plays) {
    final i = at['$title|$artist'.toLowerCase()];
    if (i != null) return i + 1 < album.length ? i + 1 : null;
  }
  return null;
}

/// Albums stopped partway in the last plays.
final pcUnfinishedProvider = FutureProvider<List<PcUnfinished>>((ref) async {
  final plays = [for (final p in await ref.watch(pcPlaysProvider.future)) (p.title, p.subtitle ?? '')];
  final albums = await ref.watch(playedAlbumsProvider.future);
  final data = ref.watch(browseDataProvider);
  final found = <PcUnfinished>[];
  // One at a time, and no more than Home shows: opening an album checks it with
  // the music services, and ten at once held up everything else at the start.
  for (final a in albums.take(10)) {
    if (a.contextType != ContextType.album) continue;
    AlbumPage? p;
    try {
      p = await data.albumPage(a.contextId);
    } catch (_) {}
    if (p == null) continue;
    if (nextInAlbum(p.tracks, plays) case final n?) found.add(PcUnfinished(p, n));
    if (found.length == 3) break;
  }
  return found;
});

/// Albums saved to the library in the last seven days, newest first.
final pcNewAlbumsProvider = FutureProvider<List<Album>>((ref) async {
  final v = await ref.watch(libraryProvider(const LibraryQuery(LibrarySort.recent, LibraryFilter.albums)).future);
  final since = DateTime.now().subtract(const Duration(days: 7)).millisecondsSinceEpoch;
  final all = [for (final e in [...v.pinned, ...v.items]) if (e.album != null && (e.addedAt?.toInt() ?? 0) >= since) e]..sort((a, b) => b.addedAt!.toInt().compareTo(a.addedAt!.toInt()));
  return [for (final e in all) e.album!];
});

/// When each liked song was liked.
final pcLikedAtProvider = FutureProvider<Map<String, int>>((ref) async {
  ref.watch(likedTracksProvider);
  try {
    return {for (final l in await likedTracks(limit: 5000, offset: 0)) l.track.id: l.likedAt.toInt()};
  } catch (_) {
    return const {};
  }
});

/// The file a song plays from on this PC, or null when it has none.
Future<String?> songFile(Track t) async {
  if (t.isLocal) {
    for (final f in await localTracks()) {
      if (f.track.id == t.id) return f.path;
    }
    return null;
  }
  for (final d in await listDownloads()) {
    if (d.trackId == t.id) return d.filePath;
  }
  return null;
}

/// Opens File Explorer with [path] chosen. False when the file is gone.
Future<bool> showInExplorer(String path) async {
  if (!File(path).existsSync()) return false;
  try {
    // Explorer always exits with 1, so only a failure to start counts.
    await Process.start('explorer.exe', ['/select,${path.replaceAll('/', r'\')}']);
    return true;
  } catch (e) {
    appLog('[files] explorer ${e.runtimeType}');
    return false;
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// "Today", "Yesterday", "Tuesday", "3 Dec", "3 Dec 2025".
String dayWords(int ms, {DateTime? now}) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  final n = now ?? DateTime.now();
  final days = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(d.year, d.month, d.day)).inDays;
  if (days == 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days > 1 && days < 7) return const ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'][d.weekday - 1];
  return '${d.day} ${_months[d.month - 1]}${d.year == n.year ? '' : ' ${d.year}'}';
}

String clockWords(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
