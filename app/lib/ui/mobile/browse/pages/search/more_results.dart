/// How many results Search would add when the phone is back online.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers.dart';

/// (query, how many results are on screen) -> extra online results; 0 when
/// unknown (the online search fails or times out while offline).
final moreOnlineProvider = FutureProvider.family<int, (String, int)>((ref, key) async {
  try {
    final v = await ref.watch(browseDataProvider).search(key.$1, offline: false).timeout(const Duration(seconds: 3));
    final total = v.tracks.length + v.versions.length + v.albums.length + v.artists.length + v.localPlaylists.length + v.remotePlaylists.length;
    final more = total - key.$2;
    return more > 0 ? more : 0;
  } catch (_) {
    return 0;
  }
});
