import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart';
import 'package:serene_music/core/state/audio_settings_provider.dart';
import 'package:serene_music/core/state/conditions.dart';
import 'package:serene_music/core/state/queue_providers.dart';
import 'package:serene_music/core/state/sleep_timer_provider.dart';

void main() {
  test('networkKindFrom', () {
    expect(networkKindFrom([]), NetworkKind.none);
    expect(networkKindFrom([ConnectivityResult.none]), NetworkKind.none);
    expect(networkKindFrom([ConnectivityResult.mobile]), NetworkKind.mobile);
    expect(
      networkKindFrom([ConnectivityResult.wifi, ConnectivityResult.mobile]),
      NetworkKind.wifi,
    );
    expect(networkKindFrom([ConnectivityResult.ethernet]), NetworkKind.wifi);
    expect(networkKindFrom([ConnectivityResult.vpn]), NetworkKind.other);
  });

  test('copyAudioSettings changes one field and clamps balance', () {
    const s = AudioSettings(
      wifiQuality: StreamQuality.high,
      mobileQuality: StreamQuality.normal,
      downloadQuality: StreamQuality.high,
      dataSaver: false,
      normalisation: true,
      mono: false,
      balance: 0,
    );
    final a = copyAudioSettings(s, mono: true, balance: 3);
    expect(a.mono, true);
    expect(a.balance, 1.0);
    expect(a.wifiQuality, StreamQuality.high);
    expect(copyAudioSettings(s, balance: -2).balance, -1.0);
  });

  test('repeat cycles off, all, one', () {
    expect(QueueController.nextRepeat(RepeatMode.off), RepeatMode.all);
    expect(QueueController.nextRepeat(RepeatMode.all), RepeatMode.one);
    expect(QueueController.nextRepeat(RepeatMode.one), RepeatMode.off);
  });

  test('SleepTimerState.active', () {
    expect(const SleepTimerState().active, false);
    expect(const SleepTimerState(endOfTrack: true).active, true);
    expect(const SleepTimerState(remaining: Duration(seconds: 5)).active, true);
  });
}
