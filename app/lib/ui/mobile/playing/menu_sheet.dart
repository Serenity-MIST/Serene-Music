import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/state/sleep_timer_provider.dart';
import 'package:serene_music/design/design.dart';

import '../ask/explain_page.dart';
import '../browse/actions.dart' show showAddToPlaylist;
import '../extras/share/share.dart';
import '../moments/aux_page.dart';
import '../you/you_common.dart' show pushYou;
import 'alarm_page.dart';
import 'bookmarks.dart';
import 'car_mode.dart';
import 'icons.dart';
import 'lyrics_prefs.dart';
import 'lyrics_share.dart';
import 'now_playing.dart' show pushFade;
import 'parts.dart';
import 'playing_backend.dart';
import 'sleep_sheet.dart';
import 'source_sheet.dart';
import 'tune_sheet.dart';
import 'wrong_song.dart';

/// The Now Playing menu: Sleep timer, Alarm, Switch source, Car mode, Share, Share lyrics,
/// High-contrast lyrics, Start radio, Add to playlist.
///
/// [ref] must belong to the page that opens the menu (not the sheet): rows run
/// after the sheet is gone, and Browse's add-to-playlist picker needs a live
/// WidgetRef.
Future<void> showPlayingMenu(BuildContext context, WidgetRef ref) {
  // Taken before the sheet exists, so nothing below touches the sheet's own context.
  final root = Navigator.of(context, rootNavigator: true).context;
  return showSereneSheet<void>(
    context,
    builder: (sheet) => _MenuSheet(
      onPick: (open) {
        Navigator.of(sheet).pop();
        open(root);
      },
      onAddToPlaylist: (trackId) {
        Navigator.of(sheet).pop();
        showAddToPlaylist(root, ref, [trackId]);
      },
    ),
  );
}

/// The small menu from a long press on the big cover (#35): Lyrics, Share
/// (and Share lyrics when there are some), Switch source. Same rows as the ⋮ menu.
/// [onLyrics] shows the lyrics view.
Future<void> showCoverQuickActions(BuildContext context, WidgetRef ref, {required VoidCallback onLyrics}) {
  final root = Navigator.of(context, rootNavigator: true).context;
  return showSereneSheet<void>(
    context,
    builder: (sheet) => _QuickActions(
      onPick: (open) {
        Navigator.of(sheet).pop();
        open(root);
      },
      onLyrics: onLyrics,
    ),
  );
}

/// "Bookmark" (and "Bookmarks" when there are some) for songs that offer them.
List<Widget> _bookmarkRows(BuildContext context, WidgetRef ref, void Function(FutureOr<void> Function(BuildContext) open) onPick, {required bool list}) {
  final t = snapshotOf(ref).track;
  if (t == null) return const [];
  final saved = ref.watch(bookmarksProvider(t.id)).value ?? const [];
  if (!bookmarkOffered(t, saved)) return const [];
  final container = ProviderScope.containerOf(context);
  final pos = snapshotOf(ref).position;
  return [
    SizedBox(height: dp(18)),
    _MenuRow(icon: PIcons.bookmark, label: 'Bookmark', note: formatClock(pos), onTap: () => onPick((c) => saveBookmark(c, container, t, pos))),
    if (list && saved.isNotEmpty) ...[
      SizedBox(height: dp(18)),
      _MenuRow(icon: PIcons.bookmark, label: 'Bookmarks', note: '${saved.length}', onTap: () => onPick((c) => showBookmarks(c, t))),
    ],
  ];
}

class _QuickActions extends ConsumerWidget {
  const _QuickActions({required this.onPick, required this.onLyrics});
  final void Function(FutureOr<void> Function(BuildContext) open) onPick;
  final VoidCallback onLyrics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = snapshotOf(ref).track;
    return PxSheet(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _MenuRow(icon: PIcons.lyrics, label: 'Lyrics', onTap: t == null ? null : () => onPick((_) => onLyrics())),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.share, label: 'Share', onTap: t == null ? null : () => onPick((c) => showShareSheet(c, target: ShareTarget.track(t)))),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.swap, label: 'Switch source', onTap: t == null ? null : () => onPick((c) => showSereneSheet<void>(c, builder: (_) => const SourceSheet()))),
        ..._bookmarkRows(context, ref, onPick, list: false),
      ]),
    );
  }
}

class _MenuSheet extends ConsumerWidget {
  const _MenuSheet({required this.onPick, required this.onAddToPlaylist});
  final void Function(FutureOr<void> Function(BuildContext) open) onPick;
  final void Function(String trackId) onAddToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = snapshotOf(ref).track;
    final sleep = ref.watch(sleepTimerStateProvider);
    final songsLeft = ref.watch(sleepSongsProvider);
    final sleepNote = songsLeft != null ? sereneCount(songsLeft.toGo + 1, 'song') : sleep.active ? (sleep.endOfTrack ? 'End of song' : formatClock(sleep.remaining ?? Duration.zero)) : null;
    final backend = ref.read(playingBackendProvider);
    final lyrics = t == null ? null : ref.watch(lyricsProvider(t.id)).value;
    final canShareLyrics = t != null && lyrics != null && shareableLines(lyrics).isNotEmpty;
    final contrast = ref.watch(lyricsHighContrastProvider);
    return PxSheet(
      scrollable: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _MenuRow(
          icon: SereneIcons.sparkles,
          label: "Change what's next",
          onTap: t == null ? null : () => onPick((c) => showSereneSheet<void>(c, builder: (_) => TuneSheet(track: t, page: c))),
        ),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.moon, label: 'Sleep timer', note: sleepNote, onTap: () => onPick((c) => showSereneSheet<void>(c, builder: (_) => const SleepSheet()))),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.alarm, label: 'Alarm', onTap: () => onPick(openAlarm)),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.swap, label: 'Switch source', onTap: t == null ? null : () => onPick((c) => showSereneSheet<void>(c, builder: (_) => const SourceSheet()))),
        if (t != null && !t.isLocal) ...[
          SizedBox(height: dp(18)),
          _MenuRow(icon: SereneIcons.close, label: 'Wrong song', onTap: () => onPick((c) => markWrongSong(c, t))),
        ],
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.car, label: 'Car mode', onTap: () => onPick((c) => pushFade(c, const CarModePage()))),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.share, label: 'Share', onTap: t == null ? null : () => onPick((c) => showShareSheet(c, target: ShareTarget.track(t)))),
        ..._bookmarkRows(context, ref, onPick, list: true),
        SizedBox(height: dp(18)),
        _MenuRow(
          icon: PIcons.lyrics,
          label: 'Share lyrics',
          onTap: !canShareLyrics ? null : () => onPick((c) => openLyricsShare(c, ref, t, lyrics)),
        ),
        SizedBox(height: dp(18)),
        _MenuRow(
          icon: PIcons.calm,
          label: 'High-contrast lyrics',
          note: contrast ? 'On' : 'Off',
          onTap: () {
            SereneHaptics.toggle();
            ref.read(lyricsHighContrastProvider.notifier).set(!contrast);
          },
        ),
        SizedBox(height: dp(18)),
        _MenuRow(
          icon: SereneIcons.radioWaves,
          label: 'Start radio',
          onTap: t == null
              ? null
              : () => onPick((c) async {
                    try {
                      await backend.startRadio(t.id);
                      if (c.mounted) showSereneMessage(c, 'Radio started');
                    } catch (_) {
                      if (c.mounted) showSereneMessage(c, "Couldn't start the radio.");
                    }
                  }),
        ),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.queue, label: 'Add to playlist', onTap: t == null ? null : () => onAddToPlaylist(t.id)),
        SizedBox(height: dp(18)),
        _MenuRow(
          icon: PIcons.lyrics,
          label: 'Explain lyrics',
          onTap: lyrics == null || lyrics.instrumental ? null : () => onPick((c) => pushYou<void>(c, ExplainLyricsPage(track: t!))),
        ),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.queue, label: 'Pass the aux', onTap: () => onPick((c) => pushYou<void>(c, const AuxPage()))),
      ]),
    );
  }
}

class _MenuRow extends StatelessWidget {
  const _MenuRow({required this.icon, required this.label, required this.onTap, this.note});
  final Object icon;
  final String label;
  final String? note;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Semantics(
          button: true,
          label: label,
          child: PressableSurface(
            height: fitText(context, dp(120)),
            color: SereneColors.surface,
            padding: EdgeInsets.symmetric(horizontal: dp(44)),
            onTap: onTap,
            child: Row(children: [
              PIcon(icon, size: dp(48)),
              SizedBox(width: dp(28)),
              Expanded(child: Text(label, style: SereneType.row)),
              if (note != null) Text(note!, style: SereneType.meta.copyWith(color: SereneColors.amber)),
            ]),
          ),
        ),
      );
}
