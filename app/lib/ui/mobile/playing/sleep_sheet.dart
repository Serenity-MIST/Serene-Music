import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/state/sleep_timer_provider.dart';
import 'package:serene_music/design/design.dart';

import 'car_mode.dart' show PxPill, PxSheet, pxText;
import 'icons.dart';
import 'parts.dart' show RingPainter;
import 'playing_backend.dart';

/// Minutes the user last picked, so the ring can show how much is left.
final sleepPresetProvider = NotifierProvider<SleepPreset, int?>(SleepPreset.new);

class SleepPreset extends Notifier<int?> {
  @override
  int? build() => null;
  void set(int? v) => state = v;
}

/// The clock the sheet reads for "Music stops at ...". Tests override it.
final sleepClockProvider = Provider<DateTime Function()>((ref) => DateTime.now);

String _hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class SleepSheet extends ConsumerWidget {
  const SleepSheet({super.key});
  static const presets = [15, 30, 45, 60];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(sleepTimerStateProvider);
    final backend = ref.read(playingBackendProvider);
    final chosen = ref.watch(sleepPresetProvider);
    final remaining = st.remaining;
    final progress = (remaining != null && chosen != null) ? remaining.inSeconds / (chosen * 60) : 1.0;
    final stopsAt = remaining == null ? null : _hhmm(ref.watch(sleepClockProvider)().add(remaining));

    return PxSheet(
      title: 'Sleep timer',
      trailing: st.active ? PxPill(label: 'Turn off', kind: ButtonKind.outline, height: 90, hPad: 36, fontPx: 30, onTap: () => backend.sleepCancel()) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: dp(st.active ? 44 : 40)),
        if (st.active) ...[
          Row(children: [
            SizedBox.square(
              dimension: dp(300),
              child: CustomPaint(
                painter: RingPainter(progress: progress, radius: dp(135), stroke: dp(16), track: SereneColors.fillStrong),
                child: Center(
                  child: st.endOfTrack
                      ? PIcon(PIcons.note, size: dp(100))
                      : Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(formatClock(remaining ?? Duration.zero), style: pxText(72, w: FontWeight.w900, track: -0.02, height: 1.1)),
                          Text('left', style: SereneType.meta),
                        ]),
                ),
              ),
            ),
            SizedBox(width: dp(56)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(st.endOfTrack ? 'Music stops after this song' : st.fading ? 'Fading out now' : 'Music stops at $stopsAt', style: SereneType.rowStrong),
                if (!st.endOfTrack) ...[
                  SizedBox(height: dp(14)),
                  Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    // The mockup icon has margin-top -2, so the row is 38 high, not 40.
                    SizedBox(
                      height: dp(38),
                      width: dp(40),
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minHeight: 0,
                        maxHeight: dp(40),
                        child: Transform.translate(offset: Offset(0, dp(-2)), child: PIcon(PIcons.fadeWave, size: dp(40), color: SereneColors.ink2)),
                      ),
                    ),
                    SizedBox(width: dp(14)),
                    Expanded(child: Text('Fades out over the last minute', style: SereneType.meta)),
                  ]),
                ],
              ]),
            ),
          ]),
          SizedBox(height: dp(52)),
        ],
        Row(children: [
          for (var i = 0; i < presets.length; i++) ...[
            if (i > 0) SizedBox(width: dp(20)),
            Expanded(
              child: _Choice(
                label: '${presets[i]} min',
                on: !st.endOfTrack && st.active && chosen == presets[i],
                onTap: () async {
                  ref.read(sleepPresetProvider.notifier).set(presets[i]);
                  await backend.sleepStart(presets[i]);
                },
              ),
            ),
          ],
        ]),
        SizedBox(height: dp(20)),
        _Choice(
          label: 'End of song',
          icon: PIcons.note,
          on: st.endOfTrack,
          onTap: () async {
            ref.read(sleepPresetProvider.notifier).set(null);
            await backend.sleepEndOfTrack();
          },
        ),
      ]),
    );
  }
}

/// `.choice`: 120 px pill, surface; on = amber with ground text.
class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.on, required this.onTap, this.icon});
  final String label;
  final Object? icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = on ? SereneColors.ground : SereneColors.ink;
    return Semantics(
      button: true,
      selected: on,
      label: label,
      child: PressableSurface(
        height: dp(120),
        color: on ? SereneColors.amber : SereneColors.surface,
        pressed: on ? SereneColors.amberPressed : SereneColors.surface2,
        alignment: Alignment.center,
        onTap: onTap,
        child: Row(mainAxisAlignment: MainAxisAlignment.center, mainAxisSize: MainAxisSize.min, children: [
          if (icon != null) ...[PIcon(icon!, size: dp(44), color: fg), SizedBox(width: dp(16))],
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pxText(34, w: FontWeight.w700, height: 1.0, color: fg))),
        ]),
      ),
    );
  }
}
