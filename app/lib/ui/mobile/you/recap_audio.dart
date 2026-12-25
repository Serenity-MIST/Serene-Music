/// The music behind "Your year in music": a short clip per story card.
///
/// The story UI only talks to [RecapAudio]. The real one plays clips on its
/// own media_kit players (never the user's player), fades the user's song
/// down on `enter()` and back on `leave()`, and swallows every audio error.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' as mk;

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/player/mpv_guard.dart';
import '../../../core/player/player_providers.dart';
import '../../../core/player/serene_player.dart';

/// What the story calls. Never throws.
abstract class RecapAudio {
  /// Story opened.
  Future<void> enter();

  /// Card shown: fade to a short part of this song; null = fade to silence.
  Future<void> playClip(api.Track? track);

  /// Press-and-hold: pause the clip.
  Future<void> hold();

  /// Let go: carry on.
  Future<void> release();

  /// Story closed: stop clips, bring the user's song back.
  Future<void> leave();
}

/// Does nothing. For tests and for screens without sound.
class SilentRecapAudio implements RecapAudio {
  const SilentRecapAudio();
  @override
  Future<void> enter() async {}
  @override
  Future<void> playClip(api.Track? track) async {}
  @override
  Future<void> hold() async {}
  @override
  Future<void> release() async {}
  @override
  Future<void> leave() async {}
}

/// The real one. Its player is disposed with the provider.
final recapAudioProvider = Provider.autoDispose<RecapAudio>((ref) {
  final audio = ClipRecapAudio(
    clipSource: ref.watch(recapClipSourceProvider),
    main: ref.watch(mainPlaybackProvider),
    newPlayer: MediaKitClipPlayer.new,
  );
  ref.onDispose(audio.dispose);
  return audio;
});

// ---------------------------------------------------------------------------
// Clip source

/// Where a clip's audio comes from.
class ClipSource {
  const ClipSource(this.url, {this.headers = const {}});

  /// A file path or an address.
  final String url;
  final Map<String, String> headers;
}

/// Finds the audio for a song without touching the queue, history or stats.
abstract class RecapClipSource {
  /// Null = no clip for this song (the card stays silent).
  Future<ClipSource?> resolve(api.Track track);
}

final recapClipSourceProvider = Provider.autoDispose<RecapClipSource>(
  (ref) => PreviewClipSource(),
);

/// Resolves every song with the core's `previewStream` (a downloaded file
/// first, then the best stream), without touching the queue, history, stats
/// or the saved pick. Each result is kept for the life of the source (one
/// story). Errors give no clip.
class PreviewClipSource implements RecapClipSource {
  PreviewClipSource({
    Future<api.ResolvedStream?> Function(String trackId)? preview,
  }) : _preview = preview ?? ((id) => api.previewStream(trackId: id));

  final Future<api.ResolvedStream?> Function(String trackId) _preview;
  final Map<String, Future<ClipSource?>> _cache = {};

  @override
  Future<ClipSource?> resolve(api.Track track) {
    final id = track.id;
    return _cache[id] ??= () async {
      try {
        final s = await _preview(id);
        if (s == null || s.url.isEmpty) return null;
        return ClipSource(s.url, headers: s.headers);
      } catch (e) {
        _cache.remove(id); // try again next time
        if (kDebugMode) debugPrint('recap audio: $e');
        return null;
      }
    }();
  }
}

// ---------------------------------------------------------------------------
// The user's own player

/// The little part of the main player the story needs.
abstract class MainPlayback {
  bool get playing;
  Future<void> pause();
  Future<void> play();
}

final mainPlaybackProvider = Provider<MainPlayback>((ref) {
  final player = ref.watch(serenePlayerProvider);
  return _SereneMainPlayback(player);
});

class _SereneMainPlayback implements MainPlayback {
  _SereneMainPlayback(this._p);
  final SerenePlayer _p;
  @override
  bool get playing => _p.snapshot.playing;
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> play() => _p.play();
}

// ---------------------------------------------------------------------------
// Clip player

/// One audio player for clips. Volume is 0..1.
abstract class ClipPlayer {
  Future<void> open(ClipSource source, Duration start);
  Future<void> play();
  Future<void> pause();
  Future<void> setVolume(double v);
  Future<void> stop();
  Future<void> dispose();
}

class MediaKitClipPlayer implements ClipPlayer {
  MediaKitClipPlayer() : _p = mk.Player() {
    unawaited(MpvGuard.watch(_p));
  }
  final mk.Player _p;

  @override
  Future<void> open(ClipSource s, Duration start) async {
    await _p.setVolume(0);
    await _p.setPlaylistMode(mk.PlaylistMode.single);
    await _p.open(
      mk.Media(
        s.url,
        httpHeaders: s.headers.isEmpty ? null : s.headers,
        start: start == Duration.zero ? null : start,
      ),
      play: false,
    );
  }

  @override
  Future<void> play() => _p.play();
  @override
  Future<void> pause() => _p.pause();
  @override
  Future<void> setVolume(double v) => _p.setVolume((v.clamp(0.0, 1.0)) * 100);
  @override
  Future<void> stop() => _p.stop();
  @override
  Future<void> dispose() => MpvGuard.close(_p);
}

// ---------------------------------------------------------------------------
// The real thing

/// Where a clip starts: 30% in, at most 30 s; 0 when the length is unknown.
Duration clipStart(api.Track t) {
  final ms = t.durationMs;
  if (ms == null || ms <= 0) return Duration.zero;
  final a = (ms.toInt() * 0.3).round();
  return Duration(milliseconds: a < 30000 ? a : 30000);
}

class _Slot {
  _Slot(this.player);
  final ClipPlayer player;
  String? trackId;
  double volume = 0;
  int ramp = 0; // bumped to cancel a running ramp
}

class ClipRecapAudio implements RecapAudio {
  ClipRecapAudio({
    required this.clipSource,
    required this.main,
    required this.newPlayer,
    this.fade = const Duration(milliseconds: 600),
    this.step = const Duration(milliseconds: 40),
    this.holdFade = const Duration(milliseconds: 120),
  });

  final RecapClipSource clipSource;
  final MainPlayback main;
  final ClipPlayer Function() newPlayer;
  final Duration fade;
  final Duration step;
  final Duration holdFade;

  final List<_Slot> _slots = [];
  _Slot? _current;
  int _token = 0;
  bool _pausedMain = false;
  bool _held = false;
  bool _disposed = false;
  Future<void>? _leaving;

  _Slot _spare() {
    for (final s in _slots) {
      if (s != _current && s.trackId == null) return s;
    }
    final s = _Slot(newPlayer());
    _slots.add(s);
    return s;
  }

  /// Ramps one slot's volume with a small timer. A newer ramp on the same
  /// slot cancels this one.
  Future<void> _ramp(_Slot s, double to, Duration d) async {
    final id = ++s.ramp;
    final from = s.volume;
    if (d <= Duration.zero || (from - to).abs() < 0.001) {
      s.volume = to;
      await _safe(() => s.player.setVolume(to));
      return;
    }
    final steps = (d.inMicroseconds / step.inMicroseconds).ceil().clamp(1, 1000);
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(step);
      if (s.ramp != id || _disposed) return;
      final v = from + (to - from) * (i / steps);
      s.volume = v;
      await _safe(() => s.player.setVolume(v));
    }
    s.volume = to;
    await _safe(() => s.player.setVolume(to));
  }

  Future<void> _safe(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (kDebugMode) debugPrint('recap audio: $e');
    }
  }

  Future<void> _fadeOutAndStop(_Slot s) async {
    await _ramp(s, 0, fade);
    if (s.volume == 0 && s != _current) {
      s.trackId = null;
      await _safe(s.player.stop);
    }
  }

  @override
  Future<void> enter() async {
    if (_disposed) return;
    _leaving = null;
    try {
      if (main.playing) {
        _pausedMain = true;
        await main.pause();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('recap audio: $e');
    }
  }

  @override
  Future<void> playClip(api.Track? track) async {
    if (_disposed) return;
    try {
      if (track != null && track.id == _current?.trackId) return;
      final token = ++_token;
      final old = _current;
      if (track == null) {
        _current = null;
        if (old != null) await _fadeOutAndStop(old);
        return;
      }
      final src = await clipSource.resolve(track);
      if (token != _token || _disposed) return;
      if (src == null) {
        _current = null;
        if (old != null) await _fadeOutAndStop(old);
        return;
      }
      final next = _spare();
      next.volume = 0;
      next.ramp++;
      try {
        await next.player.setVolume(0);
        await next.player.open(src, clipStart(track));
        if (token != _token || _disposed) return;
        next.trackId = track.id;
        if (!_held) await next.player.play();
      } catch (e) {
        next.trackId = null;
        if (kDebugMode) debugPrint('recap audio: $e');
        _current = null;
        if (old != null) await _fadeOutAndStop(old);
        return;
      }
      _current = next;
      final out = old == null ? null : _fadeOutAndStop(old);
      final target = _held ? 0.0 : 1.0;
      await Future.wait([
        _ramp(next, target, fade),
        ?out,
      ]);
    } catch (e) {
      if (kDebugMode) debugPrint('recap audio: $e');
    }
  }

  @override
  Future<void> hold() async {
    if (_disposed) return;
    _held = true;
    final s = _current;
    if (s == null) return;
    await _ramp(s, 0, holdFade);
    if (_held) await _safe(s.player.pause);
  }

  @override
  Future<void> release() async {
    if (_disposed) return;
    _held = false;
    final s = _current;
    if (s == null) return;
    await _safe(s.player.play);
    await _ramp(s, 1, holdFade);
  }

  @override
  Future<void> leave() => _leaving ??= _leave();

  Future<void> _leave() async {
    if (_disposed) return;
    try {
      _token++;
      _held = false;
      final cur = _current;
      _current = null;
      await Future.wait([
        for (final s in _slots)
          if (s.trackId != null || s == cur) _fadeOutAndStop(s),
      ]);
      for (final s in _slots) {
        s.trackId = null;
      }
      if (_pausedMain) {
        _pausedMain = false;
        await main.play();
      }
    } catch (e) {
      if (kDebugMode) debugPrint('recap audio: $e');
    }
  }

  Future<void> dispose() async {
    if (_disposed) return;
    // Let a running leave() finish (or do it now) so the user's song
    // always comes back and the fades are not cut.
    await leave();
    _disposed = true;
    _token++;
    for (final s in _slots) {
      s.ramp++;
      await _safe(s.player.dispose);
    }
    _slots.clear();
  }
}
