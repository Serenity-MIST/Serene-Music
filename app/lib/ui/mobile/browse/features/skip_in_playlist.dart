/// "Skip in this playlist": the song stays in the playlist, greyed, and is not played.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../actions.dart';
import 'home_extras.dart';

/// Is [trackId] set to be skipped in [playlistId] (by what has loaded so far)?
bool isSkippedIn(WidgetRef ref, String playlistId, String trackId) =>
    ref.read(skippedInPlaylistProvider(playlistId)).value?.contains(trackId) ?? false;

/// Sets or clears the skip, then refreshes the list. Says what happened.
Future<void> setSkipInPlaylist(BuildContext context, WidgetRef ref, String playlistId, String trackId, bool skip) async {
  try {
    await ref.read(homeExtrasBackendProvider).setSkipped(playlistId, trackId, skip);
    ref.invalidate(skippedInPlaylistProvider(playlistId));
    if (context.mounted) showToast(context, skip ? 'Will be skipped in this playlist' : 'Will play again in this playlist');
  } catch (e) {
    if (context.mounted) showToast(context, errorText(e, 'That did not work.'));
  }
}
