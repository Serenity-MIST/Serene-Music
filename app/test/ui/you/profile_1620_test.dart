// Renders the Profile page with the user's complaint data (signed in, two phones synced,
// a long "Listening since" line) at 360 dp. Copy build/screens/you-profile-*.png to
// plans/phone-shots/you-profile-1620/ for looking at.
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';
import 'render360.dart';

/// Two phones, both synced; the totals are per phone.
class TwoPhonesBackend extends FakeBackend {
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  @override
  Future<api.DeviceInfo> deviceInfo() async => const api.DeviceInfo(deviceId: 'd1', deviceName: 'Phone', platform: api.DevicePlatform.android, coreVersion: '0');
  @override
  Future<List<api.Device>> devices() async => [
    api.Device(id: 'd1', name: 'Phone', platform: api.DevicePlatform.android, firstSeenAt: DateTime(2026, 12, 1).millisecondsSinceEpoch, lastSeenAt: nowMs),
    api.Device(id: 'd2', name: 'Phone', platform: api.DevicePlatform.android, firstSeenAt: DateTime(2026, 12, 3).millisecondsSinceEpoch, lastSeenAt: nowMs - 3600000),
  ];
  @override
  Future<api.SyncStatus> syncStatus() async => api.SyncStatus(phase: api.SyncPhase.upToDate, pendingChanges: 0, failedChanges: 0, roundRunning: false, lastSyncedAt: nowMs);
  @override
  Future<api.AuthSession?> authSession() async => const api.AuthSession(userId: 'u', email: 'a@b.c', isAnonymous: false, expiresAt: 0);
  @override
  Future<api.StatsSummary> statsSummary(api.StatsPeriod p) async => api.StatsSummary(
    period: p,
    totals: api.ListeningTotals(
      total: dur('3 h 31 min', 12660000),
      plays: 90,
      perDevice: [
        api.DeviceTotal(deviceId: 'd1', deviceName: 'Phone', time: dur('2 h 38 min', 9480000)),
        api.DeviceTotal(deviceId: 'd2', deviceName: 'Phone', time: dur('53 m', 3180000)),
      ],
    ),
    topTracks: const [],
    topArtists: const [],
    topAlbums: const [],
    topGenres: const [],
    streaks: const api.Streaks(currentDays: 12, longestDays: 30),
    heatmap: api.Heatmap(minutes: Uint32List.fromList(List.filled(168, 0)), maxMinutes: 0),
  );
}

Widget profile(FakeBackend b) => ProviderScope(
  overrides: [...hostOverrides(b)],
  child: const Scaffold(body: SafeArea(child: ProfilePage())),
);

void main() {
  StaggerIn.enabled = false;
  testWidgets('render profile 360dp', (t) => render360(t, 'you-profile', profile(TwoPhonesBackend()), height: 1600));
  testWidgets('render profile 360dp 1.3x', (t) => render360(t, 'you-profile-1.3x', profile(TwoPhonesBackend()), height: 1600, textScale: 1.3));
}
