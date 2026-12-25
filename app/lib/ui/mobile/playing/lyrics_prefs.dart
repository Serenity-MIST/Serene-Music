/// Lyrics preferences kept on this phone (device settings, JSON values):
/// the line preview (#42), high contrast (#92) and the per-song timing
/// nudge (#43), plus the calm "Lyrics timing" control.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';

import '../you/settings_registry_page.dart' show deviceSettingProvider;
import 'playing_backend.dart';

/// Device-setting keys.
const lyricsPreviewKey = 'lyrics_preview';
const lyricsHighContrastKey = 'lyrics_high_contrast';
const lyricsOffsetsKey = 'lyrics_offsets';

/// One nudge step and the furthest a song can be moved either way.
const lyricsNudgeStepMs = 250;
const lyricsMaxOffsetMs = 10000;

/// The one rule every lyric view uses to find the current line:
/// look up lines at `position + offset`. A positive offset shows lyrics
/// earlier, a negative one later.
Duration lyricsClock(Duration position, int offsetMs) =>
    position + Duration(milliseconds: offsetMs); // a lyrics offset, not motion

/// "In sync", "+0.5 s" (lyrics earlier) or "−1.25 s" (lyrics later).
String lyricsOffsetLabel(int offsetMs) {
  if (offsetMs == 0) return 'In sync';
  final secs = (offsetMs.abs() / 1000).toStringAsFixed(offsetMs.abs() % 1000 == 0 ? 0 : (offsetMs.abs() % 500 == 0 ? 1 : 2));
  return '${offsetMs > 0 ? '+' : '−'}$secs s';
}

/// Writes a setting and tells the Settings page. The news about our own write
/// is not read back: a second change could still be on its way.
mixin _OwnWrites<T> on Notifier<T> {
  int _writes = 0;
  bool get _ours => _writes > 0;

  Future<void> _write(String key, String json) async {
    _writes++;
    try {
      await ref.read(playingBackendProvider).setDeviceSetting(key, json);
      if (_writes == 1 && ref.mounted) {
        ref.invalidate(deviceSettingProvider(key));
        await ref.read(deviceSettingProvider(key).future).catchError((Object _) => null);
      }
    } finally {
      _writes--;
    }
  }
}

/// A bool device setting that reads at once (the default) and corrects itself
/// when the stored value arrives.
abstract class _BoolSetting extends Notifier<bool> with _OwnWrites<bool> {
  String get key;
  bool get fallback;
  bool _written = false;

  @override
  bool build() {
    // The Settings page writes a setting and then invalidates this provider:
    // read the new value at once instead of at the next start.
    ref.listen(deviceSettingProvider(key), (_, _) {
      if (_ours) return;
      _written = false;
      _load();
    });
    _load();
    return fallback;
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(playingBackendProvider).deviceSetting(key);
      if (_written || raw == null) return;
      final v = jsonDecode(raw);
      if (v is bool) state = v;
    } catch (_) {}
  }

  Future<void> set(bool on) async {
    _written = true;
    state = on;
    await _write(key, jsonEncode(on));
  }
}

class _PreviewNotifier extends _BoolSetting {
  @override
  String get key => lyricsPreviewKey;
  @override
  bool get fallback => true;
}

class _HighContrastNotifier extends _BoolSetting {
  @override
  String get key => lyricsHighContrastKey;
  @override
  bool get fallback => false;
}

/// #42: show a line or two of lyrics under the cover. Default on.
final lyricsPreviewProvider = NotifierProvider<_PreviewNotifier, bool>(_PreviewNotifier.new);

/// #92: solid white lyrics with a scrim in Calm. Default off.
final lyricsHighContrastProvider = NotifierProvider<_HighContrastNotifier, bool>(_HighContrastNotifier.new);

/// #43: per-song timing offsets in ms, track id to offset.
class LyricsOffsetsNotifier extends Notifier<Map<String, int>> with _OwnWrites<Map<String, int>> {
  bool _written = false;

  @override
  Map<String, int> build() {
    // "Reset" on the Settings page writes and invalidates this: re-read at once.
    ref.listen(deviceSettingProvider(lyricsOffsetsKey), (_, _) {
      if (_ours) return;
      _written = false;
      _load();
    });
    _load();
    return const {};
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(playingBackendProvider).deviceSetting(lyricsOffsetsKey);
      if (_written || raw == null) return;
      final v = jsonDecode(raw);
      if (v is Map) {
        state = {
          for (final e in v.entries)
            if (e.value is num) e.key.toString(): (e.value as num).round().clamp(-lyricsMaxOffsetMs, lyricsMaxOffsetMs),
        };
      }
    } catch (_) {}
  }

  int offsetFor(String trackId) => state[trackId] ?? 0;

  /// Moves a song's lyrics by [deltaMs] (use [lyricsNudgeStepMs] steps),
  /// clamped to plus or minus 10 s, and remembers it.
  Future<void> nudge(String trackId, int deltaMs) => _put(trackId, offsetFor(trackId) + deltaMs);

  Future<void> reset(String trackId) => _put(trackId, 0);

  Future<void> _put(String trackId, int ms) async {
    _written = true;
    final v = ms.clamp(-lyricsMaxOffsetMs, lyricsMaxOffsetMs);
    final next = {...state};
    if (v == 0) {
      next.remove(trackId);
    } else {
      next[trackId] = v;
    }
    state = next;
    await _write(lyricsOffsetsKey, jsonEncode(next));
  }
}

final lyricsOffsetsProvider = NotifierProvider<LyricsOffsetsNotifier, Map<String, int>>(LyricsOffsetsNotifier.new);

/// A song's offset in ms (0 when none); watch this in a lyric view.
final lyricsOffsetProvider = Provider.family<int, String>((ref, id) => ref.watch(lyricsOffsetsProvider)[id] ?? 0);

/// Calm "Lyrics timing" control: Earlier, the current nudge, Later, Reset.
/// Show it inside the lyrics view on request. Every button is at least 48 dp.
class LyricsTimingBar extends ConsumerWidget {
  const LyricsTimingBar(this.trackId, {super.key});
  final String trackId;

  static const _h = 56.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ms = ref.watch(lyricsOffsetProvider(trackId));
    final n = ref.read(lyricsOffsetsProvider.notifier);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Lyrics timing', textAlign: TextAlign.center, style: SereneType.caption),
        SizedBox(height: dp(24)),
        Row(children: [
          Expanded(child: _Step(label: 'Earlier', hint: 'Show lyrics a little earlier', onTap: ms >= lyricsMaxOffsetMs ? null : () => n.nudge(trackId, lyricsNudgeStepMs))),
          Semantics(
            liveRegion: true,
            label: ms == 0 ? 'Lyrics in sync' : 'Lyrics ${ms > 0 ? 'earlier' : 'later'} by ${(ms.abs() / 1000).toStringAsFixed(2)} seconds',
            excludeSemantics: true,
            child: SizedBox(
              width: 104,
              height: _h,
              child: Center(child: Text(lyricsOffsetLabel(ms), key: const ValueKey('lyrics-offset'), style: SereneType.value.copyWith(color: ms == 0 ? SereneColors.ink2 : SereneColors.amber))),
            ),
          ),
          Expanded(child: _Step(label: 'Later', hint: 'Show lyrics a little later', onTap: ms <= -lyricsMaxOffsetMs ? null : () => n.nudge(trackId, -lyricsNudgeStepMs))),
        ]),
        AnimatedSize(
          duration: SereneMotion.short,
          curve: SereneMotion.move,
          child: ms == 0
              ? const SizedBox(width: double.infinity)
              : Center(child: _Step(label: 'Reset', hint: 'Back to in sync', quiet: true, onTap: () => n.reset(trackId))),
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step({required this.label, required this.hint, required this.onTap, this.quiet = false});
  final String label;
  final String hint;
  final VoidCallback? onTap;
  final bool quiet;

  @override
  Widget build(BuildContext context) => Semantics(
        hint: hint,
        child: SerenePillButton(label: label, kind: ButtonKind.outline, small: true, expand: !quiet, onPressed: onTap),
      );
}

// ------------------------------------------------- Now Playing look settings

/// Device-setting keys for the Now Playing look.
const coverSpinKey = 'cover_spin';
const movingBackgroundKey = 'moving_background';
const lyricsBlurCoverKey = 'lyrics_blur_cover';
const npTimeLeftKey = 'np_time_left';

class _CoverSpinNotifier extends _BoolSetting {
  @override
  String get key => coverSpinKey;
  @override
  bool get fallback => false;
}

class _MovingBackgroundNotifier extends _BoolSetting {
  @override
  String get key => movingBackgroundKey;
  @override
  bool get fallback => false;
}

class _LyricsBlurNotifier extends _BoolSetting {
  @override
  String get key => lyricsBlurCoverKey;
  @override
  bool get fallback => false;
}

class _TimeLeftNotifier extends _BoolSetting {
  @override
  String get key => npTimeLeftKey;
  @override
  bool get fallback => false;
}

/// #139: the big cover turns slowly while the song plays. Default off.
final coverSpinProvider = NotifierProvider<_CoverSpinNotifier, bool>(_CoverSpinNotifier.new);

/// The colours behind Now Playing and Calm drift and pulse with the music. Default off:
/// it draws the whole screen again on every frame.
final movingBackgroundProvider = NotifierProvider<_MovingBackgroundNotifier, bool>(_MovingBackgroundNotifier.new);

/// #141: lyrics sit over a blurred, darkened copy of the cover. Default off.
final lyricsBlurCoverProvider = NotifierProvider<_LyricsBlurNotifier, bool>(_LyricsBlurNotifier.new);

/// The end time shows what is left ("−2:14") instead of the length. Remembered.
final npTimeLeftProvider = NotifierProvider<_TimeLeftNotifier, bool>(_TimeLeftNotifier.new);

class _MiniGlowNotifier extends _BoolSetting {
  @override
  String get key => 'mini_player_glow';
  @override
  bool get fallback => false;
}

/// #36: a soft glow behind the mini player. Default off. Follows the Settings switch live.
final miniGlowProvider = NotifierProvider<_MiniGlowNotifier, bool>(_MiniGlowNotifier.new);
