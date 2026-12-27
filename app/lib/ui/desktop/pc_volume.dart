/// Serene's own volume on a PC, kept between starts.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/player/player_providers.dart';
import '../mobile/playing/playing_backend.dart';

const pcVolumeKey = 'pc_volume';

/// One click that takes the sound from quiet to very loud: asked about first.
bool isLoudJump(double from, double to) => to >= 0.75 && to - from >= 0.4;

class PcVolume extends Notifier<double> {
  double _before = 1;
  Timer? _save;

  @override
  double build() {
    ref.onDispose(() => _save?.cancel());
    unawaited(_load());
    return 1;
  }

  Future<void> _load() async {
    try {
      final raw = await ref.read(playingBackendProvider).deviceSetting(pcVolumeKey);
      final v = raw == null ? null : jsonDecode(raw);
      if (v is num && ref.mounted) _apply(v.toDouble());
    } catch (_) {/* full volume, as on a first start */}
  }

  void _apply(double v) {
    state = v.clamp(0.0, 1.0);
    unawaited(ref.read(serenePlayerProvider).setUserVolume(state));
  }

  void set(double v) {
    if (v > 0) _before = v;
    _apply(v);
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 500), () {
      unawaited(ref.read(playingBackendProvider).setDeviceSetting(pcVolumeKey, jsonEncode(state)).catchError((Object _) {}));
    });
  }

  /// The loud volume a click asked for, kept until the person says yes.
  double _wanted = 0;
  DateTime? _askedAt;

  /// A click or drag on the volume line. False: [ask] was called and nothing changed yet.
  bool slide(double v, {required bool playing, required void Function(void Function() yes) ask}) {
    if (!playing || !isLoudJump(state, v)) {
      set(v);
      return true;
    }
    _wanted = v;
    final now = DateTime.now(), last = _askedAt;
    // A drag asks many times a second; one question is enough.
    if (last == null || now.difference(last) > const Duration(seconds: 2)) {
      _askedAt = now;
      ask(() {
        _askedAt = null;
        set(_wanted);
      });
    }
    return false;
  }

  void nudge(double by) => set((state + by).clamp(0.0, 1.0));

  void mute() {
    if (state > 0) {
      _before = state;
      set(0);
    } else {
      set(_before);
    }
  }
}

final pcVolumeProvider = NotifierProvider<PcVolume, double>(PcVolume.new);
