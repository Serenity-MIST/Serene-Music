/// Audio settings (qualities, data saver, normalisation, mono, balance).
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show AudioSettings, StreamQuality;
import '../player/player_providers.dart';

/// Pure copy helper (AudioSettings has no copyWith). Balance is clamped.
AudioSettings copyAudioSettings(
  AudioSettings s, {
  StreamQuality? wifiQuality,
  StreamQuality? mobileQuality,
  StreamQuality? downloadQuality,
  bool? dataSaver,
  bool? normalisation,
  bool? mono,
  double? balance,
}) => AudioSettings(
  wifiQuality: wifiQuality ?? s.wifiQuality,
  mobileQuality: mobileQuality ?? s.mobileQuality,
  downloadQuality: downloadQuality ?? s.downloadQuality,
  dataSaver: dataSaver ?? s.dataSaver,
  normalisation: normalisation ?? s.normalisation,
  mono: mono ?? s.mono,
  balance: (balance ?? s.balance).clamp(-1.0, 1.0).toDouble(),
);

class AudioSettingsNotifier extends AsyncNotifier<AudioSettings> {
  @override
  Future<AudioSettings> build() => api.audioSettings();

  /// Saves to the core, then tells the player (normalisation, mono, balance).
  Future<void> save(AudioSettings settings) async {
    await api.setAudioSettings(settings: settings);
    state = AsyncData(settings);
    try {
      await ref.read(serenePlayerProvider).applyAudioSettings(settings);
    } catch (e) {
      debugPrint('applyAudioSettings failed: $e');
    }
  }

  Future<void> _edit(AudioSettings Function(AudioSettings) f) async {
    final cur = state.value ?? await future;
    await save(f(cur));
  }

  Future<void> setWifiQuality(StreamQuality q) =>
      _edit((s) => copyAudioSettings(s, wifiQuality: q));
  Future<void> setMobileQuality(StreamQuality q) =>
      _edit((s) => copyAudioSettings(s, mobileQuality: q));
  Future<void> setDownloadQuality(StreamQuality q) =>
      _edit((s) => copyAudioSettings(s, downloadQuality: q));
  Future<void> setDataSaver(bool v) =>
      _edit((s) => copyAudioSettings(s, dataSaver: v));
  Future<void> setNormalisation(bool v) =>
      _edit((s) => copyAudioSettings(s, normalisation: v));
  Future<void> setMono(bool v) => _edit((s) => copyAudioSettings(s, mono: v));
  Future<void> setBalance(double v) =>
      _edit((s) => copyAudioSettings(s, balance: v));
}

final audioSettingsProvider =
    AsyncNotifierProvider<AudioSettingsNotifier, AudioSettings>(
      AudioSettingsNotifier.new,
    );
