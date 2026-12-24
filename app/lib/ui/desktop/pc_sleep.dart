/// The sleep timer, in a small panel above its button.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/state/sleep_timer_provider.dart';
import '../../design/design.dart';
import '../mobile/playing/playing_backend.dart' show sleepSongsProvider;
import '../mobile/playing/sleep_sheet.dart';
import '../../design/desktop/pc_kit.dart';

/// "Stops at 22:48 with a 30 second fade."
String sleepLine({required DateTime now, Duration? left, required bool songEnd, int? songs, required int fade}) {
  if (songs != null) return songs == 1 ? 'Stops after this song.' : 'Stops after $songs more songs.';
  if (songEnd) return 'Stops when this song ends.';
  if (left == null) return 'Fades the music out, then stops it.';
  final at = now.add(left);
  final clock = '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
  if (fade <= 0) return 'Stops at $clock.';
  return 'Stops at $clock with a ${fade % 60 == 0 ? '${fade ~/ 60} minute' : '$fade second'} fade.';
}

class PcSleepFlyout extends ConsumerWidget {
  const PcSleepFlyout({super.key});
  static const _times = [(15, '15 min'), (30, '30 min'), (45, '45 min'), (60, '1 hour'), (120, '2 hours')];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(sleepTimerStateProvider);
    final songs = ref.watch(sleepSongsProvider);
    final chosen = ref.watch(sleepPresetProvider);
    final tick = ref.watch(sleepCountdownProvider).value;
    final left = tick != null && tick.base == st.remaining ? tick.left : st.remaining;
    final ctl = ref.read(sleepControlProvider);
    final on = st.active || songs != null;

    Future<void> run(Future<void> f) async {
      try {
        await f;
      } catch (_) {
        if (context.mounted) showSereneMessage(context, "Couldn't change the sleep timer.");
      }
    }

    Widget choice(String text, bool picked, VoidCallback onTap) => PcTap(
      onTap: onTap,
      selected: picked,
      color: picked ? SereneColors.ink : SereneColors.transparent,
      hover: picked ? const Color(0x24000000) : PcColors.hover,
      child: Container(
        height: PcSize.control,
        alignment: Alignment.center,
        decoration: BoxDecoration(borderRadius: PcRadius.control, border: picked ? null : Border.all(color: PcColors.line, width: px(1))),
        child: Text(text, style: picked ? PcType.rowStrong.copyWith(fontSize: px(13), color: SereneColors.ground) : PcType.cell),
      ),
    );
    final all = [
      for (final (m, name) in _times) choice(name, st.active && !st.endOfTrack && songs == null && chosen == m, () => run(ctl.minutes(m))),
      choice('Song end', st.endOfTrack && songs == null, () => run(ctl.endOfSong())),
    ];

    Widget line(SereneIconData icon, String text, VoidCallback onTap) => PcTap(
      onTap: onTap,
      child: SizedBox(
        height: PcSize.control,
        child: Row(children: [SizedBox(width: px(10)), SereneIcon(icon, size: px(15), color: SereneColors.ink), SizedBox(width: px(12)), Text(text, style: PcType.cell)]),
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(header: true, child: Text('Sleep timer', style: PcType.rowStrong)),
        SizedBox(height: px(3)),
        Text(sleepLine(now: ref.watch(sleepClockProvider)(), left: left, songEnd: st.endOfTrack, songs: songs == null ? null : songs.toGo + 1, fade: ref.watch(sleepFadeSecondsProvider).value ?? 30), style: PcType.meta),
        SizedBox(height: px(12)),
        for (var r = 0; r < all.length; r += 3) ...[
          if (r > 0) SizedBox(height: px(6)),
          Row(
            children: [
              for (var i = r; i < r + 3; i++) ...[if (i > r) SizedBox(width: px(6)), Expanded(child: all[i])],
            ],
          ),
        ],
        if (on) Padding(padding: EdgeInsets.symmetric(vertical: px(9)), child: SizedBox(height: px(1), child: const ColoredBox(color: PcColors.line))),
        if (on) line(SereneIcons.close, 'Turn off timer', () => run(ctl.cancel())),
      ],
    );
  }
}
