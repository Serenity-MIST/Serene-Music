import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/state/sleep_timer_provider.dart';
import 'package:serene_music/design/design.dart';

import '../browse/actions.dart' show showAddToPlaylist, showToast;
import '../extras/share/share.dart';
import 'alarm_page.dart';
import 'car_mode.dart';
import 'icons.dart';
import 'now_playing.dart' show pushFade;
import 'parts.dart';
import 'playing_backend.dart';
import 'sleep_sheet.dart';
import 'source_sheet.dart';

/// The Now Playing menu: Sleep timer, Alarm, Switch source, Car mode, Share, Start radio, Add to playlist.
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

class _MenuSheet extends ConsumerWidget {
  const _MenuSheet({required this.onPick, required this.onAddToPlaylist});
  final void Function(FutureOr<void> Function(BuildContext) open) onPick;
  final void Function(String trackId) onAddToPlaylist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = snapshotOf(ref).track;
    final sleep = ref.watch(sleepTimerStateProvider);
    final sleepNote = sleep.active ? (sleep.endOfTrack ? 'End of song' : formatClock(sleep.remaining ?? Duration.zero)) : null;
    final backend = ref.read(playingBackendProvider);
    return PxSheet(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _MenuRow(icon: PIcons.moon, label: 'Sleep timer', note: sleepNote, onTap: () => onPick((c) => showSereneSheet<void>(c, builder: (_) => const SleepSheet()))),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.alarm, label: 'Alarm', onTap: () => onPick(openAlarm)),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.swap, label: 'Switch source', onTap: t == null ? null : () => onPick((c) => showSereneSheet<void>(c, builder: (_) => const SourceSheet()))),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.car, label: 'Car mode', onTap: () => onPick((c) => pushFade(c, const CarModePage()))),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.share, label: 'Share', onTap: t == null ? null : () => onPick((c) => showShareSheet(c, target: ShareTarget.track(t)))),
        SizedBox(height: dp(18)),
        _MenuRow(
          icon: SereneIcons.radioWaves,
          label: 'Start radio',
          onTap: t == null
              ? null
              : () => onPick((c) async {
                    try {
                      await backend.startRadio(t.id);
                      if (c.mounted) showToast(c, 'Radio started');
                    } catch (_) {
                      if (c.mounted) showToast(c, "Couldn't start the radio.");
                    }
                  }),
        ),
        SizedBox(height: dp(18)),
        _MenuRow(icon: PIcons.queue, label: 'Add to playlist', onTap: t == null ? null : () => onAddToPlaylist(t.id)),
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
            height: dp(120),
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
