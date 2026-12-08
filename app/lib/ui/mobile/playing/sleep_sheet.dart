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

/// The fade length in seconds, from the same device setting `sleepStart` uses
/// (`sleep_fade_seconds`); 30 when unset or unreadable.
final sleepFadeSecondsProvider = FutureProvider.autoDispose<int>((ref) async {
  try {
    final raw = await ref.read(playingBackendProvider).deviceSetting('sleep_fade_seconds');
    final v = int.tryParse((raw ?? '').replaceAll('"', ''));
    return (v == null || v < 0) ? 30 : v;
  } catch (_) {
    return 30;
  }
});

String _fadeText(int s) {
  if (s <= 0) return 'Stops without fading';
  if (s % 60 == 0) {
    final m = s ~/ 60;
    return m == 1 ? 'Fades out over the last minute' : 'Fades out over the last $m minutes';
  }
  return s == 1 ? 'Fades out over the last second' : 'Fades out over the last $s seconds';
}

/// Time left, ticking once a second: [base] is the snapshot's value it counts
/// down from. Auto-disposed, so it only runs while a sheet (or chip) is
/// watching it, and it starts over whenever the snapshot's value changes.
typedef SleepTick = ({Duration base, Duration left});

final sleepCountdownProvider = StreamProvider.autoDispose<SleepTick>((ref) {
  final base = ref.watch(sleepTimerStateProvider.select((s) => s.remaining));
  if (base == null) return const Stream.empty();
  // A real one-second timer (the countdown), not an animation.
  return Stream<SleepTick>.periodic(const Duration(seconds: 1), (i) {
    final left = base - Duration(seconds: i + 1);
    return (base: base, left: left < Duration.zero ? Duration.zero : left);
  });
});

/// Every sleep action in one place, so the sheet and the Now Playing timer
/// chip do exactly the same thing.
class SleepControl {
  SleepControl(this._ref);
  final Ref _ref;

  PlayingBackend get _b => _ref.read(playingBackendProvider);

  Future<void> minutes(int m) async {
    _ref.read(sleepSongsProvider.notifier).clear();
    _ref.read(sleepPresetProvider.notifier).set(m);
    await _b.sleepStart(m);
  }

  Future<void> endOfSong() async {
    _ref.read(sleepSongsProvider.notifier).clear();
    _ref.read(sleepPresetProvider.notifier).set(null);
    await _b.sleepEndOfTrack();
  }

  Future<void> afterSongs(int n) async {
    _ref.read(sleepPresetProvider.notifier).set(null);
    _ref.read(sleepSongsProvider.notifier).start(n);
    // A running minutes or end-of-song timer would cut in first.
    if (_ref.read(sleepTimerStateProvider).active) await _b.sleepCancel();
  }

  Future<void> cancel() async {
    _ref.read(sleepSongsProvider.notifier).clear();
    _ref.read(sleepPresetProvider.notifier).set(null);
    await _b.sleepCancel();
  }

  /// Restarts the minutes timer with what is left plus five minutes (rounded
  /// up to a whole minute). Does nothing without a minutes timer.
  Future<void> plusFive({Duration? left}) async {
    final rem = left ?? _ref.read(sleepTimerStateProvider).remaining;
    if (rem == null) return;
    await minutes((rem.inSeconds + 300 + 59) ~/ 60);
  }
}

final sleepControlProvider = Provider<SleepControl>(SleepControl.new);

String _hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

class SleepSheet extends ConsumerWidget {
  const SleepSheet({super.key});
  static const presets = [15, 30, 45, 60];
  static const songChoices = [2, 3, 5];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(sleepTimerStateProvider);
    final ctl = ref.read(sleepControlProvider);
    final songs = ref.watch(sleepSongsProvider);
    final chosen = ref.watch(sleepPresetProvider);
    // Ticks once a second while the sheet is open; the snapshot re-anchors it.
    final tick = ref.watch(sleepCountdownProvider).value;
    final remaining = tick != null && tick.base == st.remaining ? tick.left : st.remaining;
    final active = st.active || songs != null;
    final progress = songs != null
        ? (songs.toGo + 1) / songs.total
        : (remaining != null && chosen != null) ? (remaining.inSeconds / (chosen * 60)).clamp(0.0, 1.0) : 1.0;
    final stopsAt = remaining == null ? null : _hhmm(ref.watch(sleepClockProvider)().add(remaining));

    return PxSheet(
      title: 'Sleep timer',
      scrollable: true,
      trailing: active ? PxPill(label: 'Turn off', kind: ButtonKind.outline, height: 90, hPad: 36, fontPx: 30, onTap: () => ctl.cancel()) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(height: dp(active ? 44 : 40)),
        if (active) ...[
          Row(children: [
            SizedBox.square(
              dimension: dp(300),
              child: CustomPaint(
                painter: RingPainter(progress: progress, radius: dp(135), stroke: dp(16), track: SereneColors.fillStrong),
                child: Center(
                  child: (st.endOfTrack || songs != null)
                      ? PIcon(PIcons.note, size: dp(100))
                      : Column(mainAxisSize: MainAxisSize.min, children: [
                          Text(sereneDuration(remaining ?? Duration.zero), style: pxText(72, w: FontWeight.w900, track: -0.02, height: 1.1).tabular),
                          Text('left', style: SereneType.meta),
                        ]),
                ),
              ),
            ),
            SizedBox(width: dp(56)),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  songs != null
                      ? 'Stops after ${songs.total} songs · ${songs.toGo} to go'
                      : st.endOfTrack ? 'Music stops after this song' : st.fading ? 'Fading out now' : 'Music stops at $stopsAt',
                  style: SereneType.rowStrong.tabular,
                ),
                if (songs == null && !st.endOfTrack) ...[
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
                    Expanded(child: Text(_fadeText(ref.watch(sleepFadeSecondsProvider).value ?? 30), style: SereneType.meta)),
                  ]),
                  if (remaining != null) ...[
                    SizedBox(height: dp(24)),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SecondaryButton(label: '+5 min', small: true, outlined: true, onPressed: () {
                        SereneHaptics.tick();
                        ctl.plusFive(left: remaining);
                      }),
                    ),
                  ],
                ],
              ]),
            ),
          ]),
          SizedBox(height: dp(52)),
        ],
        for (var row = 0; row < presets.length; row += 2) ...[
          if (row > 0) SizedBox(height: dp(20)),
          Row(children: [
            for (var i = row; i < row + 2 && i < presets.length; i++) ...[
              if (i > row) SizedBox(width: dp(20)),
              Expanded(
                child: _Choice(
                  label: '${presets[i]} min',
                  small: true,
                  on: songs == null && !st.endOfTrack && st.active && chosen == presets[i],
                  onTap: () => ctl.minutes(presets[i]),
                ),
              ),
            ],
          ]),
        ],
        SizedBox(height: dp(20)),
        _Choice(
          label: 'End of this song',
          icon: PIcons.note,
          on: st.endOfTrack && songs == null,
          onTap: () => ctl.endOfSong(),
        ),
        SizedBox(height: dp(40)),
        Text('Or stop after', style: SereneType.meta),
        SizedBox(height: dp(16)),
        Row(children: [
          for (var i = 0; i < songChoices.length; i++) ...[
            if (i > 0) SizedBox(width: dp(20)),
            Expanded(
              child: _Choice(
                label: '${songChoices[i]} songs',
                small: true,
                on: songs?.total == songChoices[i],
                onTap: () => ctl.afterSongs(songChoices[i]),
              ),
            ),
          ],
        ]),
      ]),
    );
  }
}

/// A pill choice: surface, amber with ground text when on. Picking one ticks.
/// Built on the shared pill button, so the label is one line that shrinks to fit.
class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.on, required this.onTap, this.icon, this.small = false});

  /// The minute and song-count steps are chips (48 dp); "End of this song" is a full pill (56 dp).
  final bool small;
  final String label;
  final Object? icon;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        selected: on,
        child: SerenePillButton(
          label: label,
          icon: icon,
          small: small,
          expand: true,
          kind: on ? ButtonKind.amber : ButtonKind.secondary,
          color: on ? null : SereneColors.fill,
          onPressed: onTap,
        ),
      );
}
