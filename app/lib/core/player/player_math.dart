/// Pure helpers for the player: volume maths, loudness gain, the mpv audio
/// filter string, the sleep-timer fade and the gapless playlist bookkeeping.
/// No media_kit and no Rust in here, so all of it is unit-testable.
library;

import 'dart:math' as math;

/// Loudness every song is nudged towards when normalisation is on.
const double kTargetLufs = -14.0;

/// What a song of unknown loudness is taken for (most new music is about this
/// loud), so it does not stand out above the levelled ones.
const double kTypicalLufs = -10.0;

/// Gain limits for normalisation, in dB.
const double kMinGainDb = -12.0;
const double kMaxGainDb = 6.0;

/// Linear gain (1.0 = unchanged) that moves a song of [lufs] loudness to
/// [kTargetLufs], clamped to [kMinGainDb]..[kMaxGainDb]. Returns 1.0 when
/// normalisation is off; an unknown loudness counts as [kTypicalLufs].
double normalisationGain({required double? lufs, required bool enabled}) {
  if (!enabled) return 1.0;
  final known = lufs != null && lufs.isFinite ? lufs : kTypicalLufs;
  final db = (kTargetLufs - known).clamp(kMinGainDb, kMaxGainDb).toDouble();
  return math.pow(10, db / 20).toDouble();
}

/// How "Normalise volume" works for one song.
enum NormaliseMode {
  /// The setting is off.
  off,

  /// The song's loudness is known: the volume gain moves it to [kTargetLufs].
  gain,

  /// No loudness known yet: turned down like a song of [kTypicalLufs] (no
  /// filter: a levelling filter would delay the start of the song).
  guess,
}

NormaliseMode normaliseModeFor({required bool enabled, required double? lufs}) {
  if (!enabled) return NormaliseMode.off;
  final known = lufs != null && !lufs.isNaN && !lufs.isInfinite;
  return known ? NormaliseMode.gain : NormaliseMode.guess;
}

/// The one log line per song saying which mode is used.
String normaliseLogLine(NormaliseMode mode, double? lufs) => switch (mode) {
  NormaliseMode.off => '[player] normalise: off',
  NormaliseMode.gain =>
    '[player] normalise: lufs ${lufs!.toStringAsFixed(1)} → gain x${normalisationGain(lufs: lufs, enabled: true).toStringAsFixed(2)}',
  NormaliseMode.guess =>
    '[player] normalise: no loudness yet → gain x${normalisationGain(lufs: null, enabled: true).toStringAsFixed(2)}',
};

/// Remembers the `af` value mpv has, so it is only set when it changes
/// (setting it re-creates the filter chain, which is audible mid-song).
class AfTracker {
  String? _applied;

  /// [wanted] if it differs from what mpv has (and is then remembered), else null.
  /// The value mpv has now, or null before the first set.
  String? get applied => _applied;

  /// Records [value] as what mpv has (after it was set another way).
  void force(String value) => _applied = value;

  String? change(String wanted) {
    if (wanted == _applied) return null;
    _applied = wanted;
    return wanted;
  }
}

/// Final player volume (0..1): user volume x normalisation gain x fades.
/// Capped at 1.0 because the player's own range tops out there.
///
/// mpv cubes the volume it is given (half the slider sounds like half), while
/// [normGain] is a plain gain: its cube root goes in, so it comes out right.
double computeVolume({
  required double userVolume,
  double normGain = 1.0,
  double fadeFactor = 1.0,
}) {
  final v = userVolume.clamp(0.0, 1.0) * math.pow(normGain, 1 / 3) * fadeFactor.clamp(0.0, 1.0);
  return v.clamp(0.0, 1.0).toDouble();
}

/// Sleep-timer fade: 1.0 at the start of the fade window, 0.0 when the time
/// has run out. [windowMs] is the remaining time at the first fading event.
double sleepFadeFactor({required int remainingMs, required int windowMs}) {
  if (windowMs <= 0) return remainingMs <= 0 ? 0.0 : 1.0;
  return (remainingMs / windowMs).clamp(0.0, 1.0).toDouble();
}

/// mpv's `audio-channels` value: `mono` downmixes in swresample (no audio
/// filter needed), `auto-safe` is mpv's default.
String audioChannelsFor({required bool mono}) => mono ? 'mono' : 'auto-safe';

/// What the player sets in mpv for the audio settings: the `af` string and the
/// `audio-channels` value. No filter is ever set: this phone's libmpv has no usable
/// lavfi audio filters. Mono is done by `audio-channels` ([audioChannelsFor]).
({String af, String channels}) planAudioOutput({required bool mono}) => (af: '', channels: audioChannelsFor(mono: mono));

/// What to change in the media_kit playlist for a `Preload`.
class PreloadPlan {
  const PreloadPlan({required this.removeIndices, required this.add});

  /// Playlist indices to remove (older preloaded entries), highest first.
  final List<int> removeIndices;

  /// Whether to append the new entry.
  final bool add;
}

/// A song that media_kit moved on to by itself (gapless).
class AutoAdvance {
  const AutoAdvance({required this.endedTrackId, required this.newTrackId});
  final String endedTrackId;
  final String newTrackId;
}

/// Tracks which song sits at which place in media_kit's playlist, so we know
/// when it advanced on its own and which `NowPlaying` must not reload.
class GaplessBook {
  final List<String> _entries = [];
  int _index = 0;
  String? _pendingAdvance;

  String? get currentId => _entries.isEmpty ? null : _entries[_index];
  String? get preloadedId =>
      _index + 1 < _entries.length ? _entries[_index + 1] : null;
  int get length => _entries.length;
  int get index => _index;

  /// A fresh `Playlist([current])`.
  void reset(String trackId) {
    _entries
      ..clear()
      ..add(trackId);
    _index = 0;
    _pendingAdvance = null;
  }

  /// Forget everything (stop / queue ended).
  void clear() {
    _entries.clear();
    _index = 0;
    _pendingAdvance = null;
  }

  /// Plan for a `Preload` of [trackId]; updates the book as if it was done.
  /// If that song is already preloaded nothing changes, unless [force]
  /// (its link changed, so the entry must be replaced).
  PreloadPlan planPreload(String trackId, {bool force = false}) {
    if (_entries.isEmpty) {
      return const PreloadPlan(removeIndices: [], add: false);
    }
    if (!force && preloadedId == trackId) {
      return const PreloadPlan(removeIndices: [], add: false);
    }
    final remove = <int>[for (var i = _entries.length - 1; i > _index; i--) i];
    _entries.removeRange(_index + 1, _entries.length);
    _entries.add(trackId);
    return PreloadPlan(removeIndices: remove, add: true);
  }

  /// Drop the preloaded entry (its stream failed). Returns the playlist
  /// indices to remove, highest first; empty when nothing was preloaded.
  List<int> dropPreloaded() {
    final remove = <int>[for (var i = _entries.length - 1; i > _index; i--) i];
    if (remove.isNotEmpty) _entries.removeRange(_index + 1, _entries.length);
    return remove;
  }

  /// media_kit says the playlist index is now [newIndex]. Returns the advance
  /// if it moved to the preloaded entry, else null.
  AutoAdvance? onIndexChanged(int newIndex) {
    if (newIndex == _index || _entries.isEmpty) return null;
    if (newIndex == _index + 1 && newIndex < _entries.length) {
      final ended = _entries[_index];
      _index = newIndex;
      _pendingAdvance = _entries[_index];
      return AutoAdvance(endedTrackId: ended, newTrackId: _entries[_index]);
    }
    // Unexpected jump: just follow it.
    _index = newIndex.clamp(0, _entries.length - 1);
    return null;
  }

  /// True (once) if a `NowPlaying` for [trackId] is the echo of an automatic
  /// advance, meaning the song is already playing and must not be reloaded.
  bool consumeAdvanceEcho(String trackId) {
    if (_pendingAdvance != null && _pendingAdvance == trackId) {
      _pendingAdvance = null;
      return true;
    }
    return false;
  }

  /// A fresh load made the old echo stale.
  void dropPendingEcho() => _pendingAdvance = null;
}
