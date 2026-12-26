/// The extra rows in the song "more" menu: Skip and Remove (in a playlist), Pin to Home, Snooze, Rate.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/bridge/bridge.dart' show PinKind, Track;
import '../../../../design/design.dart';
import 'home_extras.dart';
import 'pins.dart';
import 'rating.dart';
import 'remove_from_playlist.dart';
import 'skip_in_playlist.dart';
import 'snooze.dart';

/// Rows for [t]. [sheet] is the menu's own context (closed first), [outer] the page's.
/// What is pinned or snoozed is read from what has loaded; the toggles themselves
/// ask the core, so a stale label cannot do the wrong thing.
List<Widget> trackFeatureRows(BuildContext sheet, BuildContext outer, WidgetRef ref, Track t, {String? playlistId}) {
  final pinned = isPinned(ref, PinKind.song, t.id);
  final snoozedList = ref.read(snoozedTracksProvider).value ?? const [];
  final snoozed = snoozedList.any((s) => s.track.id == t.id);
  void close() => Navigator.pop(sheet);
  final skipped = playlistId != null && isSkippedIn(ref, playlistId, t.id);
  return [
    if (playlistId != null)
      NavRow(
        grouped: true,
        chevron: false,
        icon: SereneIcons.skipNext,
        title: skipped ? "Don't skip" : 'Skip in this playlist',
        subtitle: skipped ? null : 'Stays in the list, greyed, and is not played',
        onTap: () {
          close();
          setSkipInPlaylist(outer, ref, playlistId, t.id, !skipped);
        },
      ),
    if (playlistId != null)
      NavRow(
        grouped: true,
        chevron: false,
        icon: SereneIcons.minus,
        title: 'Remove from this playlist',
        onTap: () {
          close();
          removeFromPlaylist(outer, ref, playlistId, t);
        },
      ),
    NavRow(
      grouped: true,
      chevron: false,
      icon: pinned ? SereneIcons.pinFilled : SereneIcons.pin,
      title: pinned ? 'Unpin from Home' : 'Pin to Home',
      onTap: () {
        close();
        togglePin(outer, ref, PinKind.song, t.id);
      },
    ),
    NavRow(
      grouped: true,
      chevron: false,
      icon: SereneIcons.star,
      title: 'Rate',
      onTap: () {
        close();
        showRatingDialog(outer, ref, t);
      },
    ),
    if (snoozed)
      NavRow(
        grouped: true,
        chevron: false,
        icon: SereneIcons.alarm,
        title: 'Unsnooze',
        onTap: () {
          close();
          unsnoozeSong(outer, ref, t.id);
        },
      )
    else
      NavRow(
        grouped: true,
        chevron: false,
        icon: SereneIcons.alarm,
        title: 'Snooze for 30 days',
        onTap: () {
          close();
          snoozeSong(outer, ref, t.id);
        },
      ),
    if (snoozedList.isNotEmpty)
      NavRow(
        grouped: true,
        chevron: false,
        icon: SereneIcons.clock,
        title: 'Snoozed songs',
        subtitle: snoozedList.length == 1 ? '1 song' : '${snoozedList.length} songs',
        onTap: () {
          close();
          openSnoozedSongs(outer);
        },
      ),
  ];
}
