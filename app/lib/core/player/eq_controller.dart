/// The equaliser: Android's own, on the audio session of Serene's player. The
/// player normally uses another way out (opensles) that has no session, so it
/// only changes to audiotrack once the equaliser is switched on.
///
/// Device settings: `eq_enabled` (default false), `eq_preset` (a name or null)
/// and `eq_bands` (a list of dB, lowest band first).
library;

import 'dart:convert';
import 'dart:math' as math;

import '../../ui/mobile/moments/core_hooks.dart' show Equaliser, EqualiserInfo;
import '../bridge/bridge.dart' as api;
import '../desktop/device_word.dart';
import '../device/device_links.dart' show appLog;
import '../device/native_bridge.dart';
import 'player_prefs.dart' show parseBoolSetting;

/// Each preset as a curve: gain in dB at some frequencies.
const _curves = <String, List<(double, double)>>{
  'Flat': [(1000, 0)],
  'More bass': [(60, 6), (230, 3.5), (900, 0)],
  'Less bass': [(60, -6), (230, -3.5), (900, 0)],
  'Clear voices': [(60, -3), (230, -1), (910, 2.5), (3600, 4), (14000, 0)],
  'Bright': [(900, 0), (3600, 3), (14000, 5)],
  'Bass and bright': [(60, 5), (230, 2), (910, -1), (3600, 2), (14000, 4)],
};

/// The presets for a phone whose bands sit at [bandsHz].
Map<String, List<double>> eqPresetsFor(List<int> bandsHz, {double minDb = -12, double maxDb = 12}) => {
  for (final c in _curves.entries)
    c.key: [for (final hz in bandsHz) double.parse(_at(c.value, hz.toDouble()).clamp(minDb, maxDb).toStringAsFixed(1))],
};

double _at(List<(double, double)> curve, double hz) {
  if (hz <= curve.first.$1) return curve.first.$2;
  for (var i = 1; i < curve.length; i++) {
    final (a, ga) = curve[i - 1];
    final (b, gb) = curve[i];
    // Ears hear pitch in steps of times two, so go along the curve that way.
    if (hz <= b) return ga + (gb - ga) * (math.log(hz / a) / math.log(b / a));
  }
  return curve.last.$2;
}

/// What the player has to do for the equaliser (`SerenePlayer` does it).
abstract class EqOutput {
  /// Use the way out that has [session]. False when it could not be set.
  Future<bool> useSession(int session);
}

/// The Android calls (SereneEqualizer.kt); faked in tests.
class EqCalls {
  const EqCalls();
  static const _native = SereneNative();
  bool get available => SereneNative.onAndroid;
  Future<int> session() async => await _native.call<int>('eqSession') ?? 0;
  Future<Map<Object?, Object?>?> info() => _native.call<Map<Object?, Object?>>('eqInfo');
  Future<bool> apply(bool enabled, List<double> gains) async => await _native.call<bool>('eqApply', {'enabled': enabled, 'gains': gains}) ?? false;
}

class EqController implements Equaliser {
  EqController(
    this._out, {
    this.calls = const EqCalls(),
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String json)? write,
    this.log = appLog,
  }) : _read = read ?? ((k) => api.getDeviceSetting(key: k)),
       _write = write ?? ((k, v) => api.setDeviceSetting(key: k, valueJson: v));

  final EqOutput _out;
  final EqCalls calls;
  final Future<String?> Function(String key) _read;
  final Future<void> Function(String key, String json) _write;
  final void Function(String line) log;

  @override
  bool get available => calls.available;

  /// At start-up, before the first song is opened. Off (the default) does nothing.
  Future<void> start() async {
    if (!available) return;
    try {
      if (!parseBoolSetting(await _read('eq_enabled'), false)) return;
      final raw = await _read('eq_bands');
      final v = raw == null ? null : jsonDecode(raw);
      await _set([if (v is List) for (final g in v) if (g is num) g.toDouble()]);
    } catch (e) {
      log('[eq] not started: ${e.runtimeType}');
    }
  }

  Future<void> _set(List<double> gains) async {
    log('[eq] on, bands in dB: ${gains.join(' ')}');
    final session = await calls.session();
    if (session <= 0 || !await _out.useSession(session)) throw StateError("The equaliser didn't start on this $deviceWord.");
    if (!await calls.apply(true, gains)) throw StateError("This $deviceWord doesn't offer an equaliser.");
  }

  @override
  Future<EqualiserInfo> info() async {
    final m = await calls.info();
    final bands = [for (final b in (m?['bandsHz'] as List<Object?>? ?? const [])) (b! as num).toInt()];
    if (m == null || bands.isEmpty) throw StateError("This $deviceWord doesn't offer an equaliser.");
    final lo = (m['minDb']! as num).toDouble(), hi = (m['maxDb']! as num).toDouble();
    return EqualiserInfo(bandsHz: bands, presets: eqPresetsFor(bands, minDb: lo, maxDb: hi), minDb: lo, maxDb: hi);
  }

  /// Saves it and applies it at once. Switched on for the first time it may
  /// only be heard from the next song.
  @override
  Future<void> apply({required bool enabled, String? preset, required List<double> gains}) async {
    await _write('eq_enabled', jsonEncode(enabled));
    await _write('eq_preset', jsonEncode(preset));
    await _write('eq_bands', jsonEncode(gains));
    if (!available) return;
    if (enabled) {
      await _set(gains);
    } else {
      // The way out stays as it is until the next start: changing it back
      // would be a gap in the music for nothing.
      await calls.apply(false, const []);
      log('[eq] off');
    }
  }
}

/// mpv's words for "the way out for the sound could not be opened".
bool isAudioOutputError(String message) {
  final m = message.toLowerCase();
  return m.contains('initialize audio device') || m.contains('audiotrack') || m.contains('audio output');
}
