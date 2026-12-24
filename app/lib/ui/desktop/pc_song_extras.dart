/// The rest of what a song, the playing song and the queue can do: everything the
/// phone has in its "more" menus, as menus of the PC.
library;

import 'package:flutter/material.dart' hide RepeatMode;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/bridge/bridge.dart';
import '../../core/player/player_providers.dart';
import '../../design/design.dart';
import '../../design/desktop/pc_kit.dart';
import '../mobile/ask/explain_page.dart';
import '../mobile/browse/actions.dart' show errorText, showAddToPlaylist;
import '../mobile/browse/add_to_playlist_checks.dart';
import '../mobile/browse/features/home_extras.dart';
import '../mobile/browse/features/pins.dart';
import '../mobile/browse/features/rating.dart';
import '../mobile/browse/features/skip_in_playlist.dart';
import '../mobile/browse/features/snooze.dart';
import '../mobile/browse/helpers.dart';
import '../mobile/browse/providers.dart';
import '../mobile/extras/credits/credits_sheet.dart';
import '../mobile/extras/edit/edit_sheet.dart';
import '../mobile/extras/extras_data.dart' show extrasDataProvider;
import '../mobile/moments/aux_page.dart';
import '../mobile/playing/bookmarks.dart';
import '../mobile/playing/lyrics_prefs.dart';
import '../mobile/playing/lyrics_share.dart';
import '../mobile/playing/playing_backend.dart';
import '../mobile/playing/tune_sheet.dart';
import '../mobile/playing/wrong_song.dart';
import '../mobile/you/you_common.dart' show pushYou;

/// Puts [songs] in [p], asking first about the ones it already holds.
Future<void> addSongsTo(BuildContext context, WidgetRef ref, Playlist p, List<Track> songs) async {
  try {
    final ids = await resolveAddToPlaylist(context, ref, p, [for (final t in songs) t.id]);
    if (ids == null) return;
    await ref.read(browseDataProvider).addToPlaylist(p.id, ids);
    refreshBrowse(ref);
    if (!context.mounted) return;
    final what = ids.length == 1 ? songs.firstWhere((t) => t.id == ids.first).title : songsLabel(ids.length);
    showSereneMessage(context, 'Added $what to ${p.name}');
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't add to ${p.name}.");
  }
}

Future<void> _try(BuildContext context, Future<void> Function() f, String done) async {
  try {
    await f();
    if (context.mounted) showSereneMessage(context, done);
  } catch (e) {
    if (context.mounted) showSereneMessage(context, errorText(e, 'That did not work.'));
  }
}

/// "More" in a song's menu. [playlistId] when it is shown in a playlist.
List<PcMenuItem?> songExtras(BuildContext context, WidgetRef ref, Track t, {String? playlistId}) {
  final pinned = isPinned(ref, PinKind.song, t.id);
  final snoozed = (ref.read(snoozedTracksProvider).value ?? const []).any((s) => s.track.id == t.id);
  final hidden = ref.read(hiddenTrackIdsProvider).value?.contains(t.id) ?? false;
  final skipped = playlistId != null && isSkippedIn(ref, playlistId, t.id);
  return [
    PcMenuItem(SereneIcons.star, 'Rate', () => showRatingDialog(context, ref, t)),
    PcMenuItem(pinned ? SereneIcons.pinFilled : SereneIcons.pin, pinned ? 'Unpin from Home' : 'Pin to Home', () => togglePin(context, ref, PinKind.song, t.id)),
    PcMenuItem(SereneIcons.alarm, snoozed ? 'Unsnooze' : 'Snooze for 30 days', () => snoozed ? unsnoozeSong(context, ref, t.id) : snoozeSong(context, ref, t.id)),
    if (playlistId != null) PcMenuItem(SereneIcons.skipNext, skipped ? "Don't skip" : 'Skip in this playlist', () => setSkipInPlaylist(context, ref, playlistId, t.id, !skipped)),
    PcMenuItem(SereneIcons.eyeOff, hidden ? 'Unhide song' : 'Hide song', () => _try(context, () async {
      if (hidden) {
        await ref.read(extrasDataProvider).unhide(EntityType.track, t.id);
      } else {
        await ref.read(browseDataProvider).hideTrack(t.id);
      }
      ref.invalidate(hiddenTrackIdsProvider);
      refreshBrowse(ref);
    }, hidden ? 'Song unhidden' : 'Song hidden')),
    null,
    PcMenuItem(SereneIcons.edit, 'Edit song info', () => showEditTrack(context, ref, t)),
    PcMenuItem(SereneIcons.info, 'Credits', () => showCreditsSheet(context, t)),
    if (!t.isLocal && !ref.read(isOfflineProvider)) PcMenuItem(SereneIcons.close, 'Wrong song', () => markWrongSong(context, t)),
  ];
}

Future<void> startSongRadio(BuildContext context, WidgetRef ref, Track t) async {
  try {
    await ref.read(playingBackendProvider).startRadio(t.id);
    if (context.mounted) showSereneMessage(context, 'Radio started from ${t.title}');
  } catch (_) {
    if (context.mounted) showSereneMessage(context, "Couldn't start the radio.");
  }
}

/// What only the song that is on can do.
List<PcMenuItem?> playingExtras(BuildContext context, WidgetRef ref, Track t) {
  final b = ref.read(playingBackendProvider);
  final lyrics = ref.read(lyricsProvider(t.id)).value;
  final marks = ref.read(bookmarksProvider(t.id)).value ?? const <Bookmark>[];
  final offset = ref.read(lyricsOffsetProvider(t.id));
  final timing = ref.read(lyricsOffsetsProvider.notifier);
  final container = ProviderScope.containerOf(context);
  return [
    PcMenuItem(SereneIcons.sparkles, "Change what's next", () => showSereneSheet<void>(context, builder: (_) => TuneSheet(track: t, page: context))),
    PcMenuItem(SereneIcons.repeat, 'Repeat this song', null, sub: [
      for (final n in const [2, 3, 5]) PcMenuItem(null, '$n times', () => _try(context, () => b.setRepeatCount(n), 'Plays $n more times')),
      PcMenuItem(null, 'Off', () => _try(context, () => b.setRepeatCount(null), 'Repeat is off')),
    ]),
    if (bookmarkOffered(t, marks)) ...[
      PcMenuItem(SereneIcons.pin, 'Bookmark this place', () => saveBookmark(context, container, t, ref.read(serenePlayerProvider).snapshot.position)),
      if (marks.isNotEmpty) PcMenuItem(SereneIcons.viewList, 'Bookmarks', () => showBookmarks(context, t)),
    ],
    if (lyrics != null && !lyrics.instrumental) ...[
      null,
      if (lyrics.synced.isNotEmpty)
        PcMenuItem(SereneIcons.clock, 'Lyrics timing (${lyricsOffsetLabel(offset)})', null, sub: [
          PcMenuItem(null, 'Earlier', () => timing.nudge(t.id, lyricsNudgeStepMs)),
          PcMenuItem(null, 'Later', () => timing.nudge(t.id, -lyricsNudgeStepMs)),
          if (offset != 0) PcMenuItem(null, 'Back to in sync', () => timing.reset(t.id)),
        ]),
      if (shareableLines(lyrics).isNotEmpty) PcMenuItem(SereneIcons.share, 'Share lyrics', () => openLyricsShare(context, ref, t, lyrics)),
      PcMenuItem(SereneIcons.lyrics, 'Explain lyrics', () => pushYou<void>(context, ExplainLyricsPage(track: t))),
    ],
    null,
    PcMenuItem(SereneIcons.queueNext, 'Pass the aux', () => pushYou<void>(context, const AuxPage())),
  ];
}

/// Puts the queue, the playing song first, in a playlist.
Future<void> saveQueue(BuildContext context, WidgetRef ref) async {
  final v = ref.read(queueViewProvider).value;
  if (v == null) return;
  await showAddToPlaylist(context, ref, [?v.current?.track.id, for (final e in v.upcoming) e.track.id]);
}
