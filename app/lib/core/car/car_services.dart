/// Starts what belongs to the car and the night, and hands the screens the
/// real voice, equaliser, car, guests and full-song classes.
library;

import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/misc.dart' show Override;

import '../../ui/mobile/browse/pages/home/other_device_card.dart' show remoteLinkProvider;
import '../../ui/mobile/moments/core_hooks.dart';
import '../bridge/bridge.dart' as api;
import '../desktop/desktop.dart';
import '../desktop/desktop_nightly.dart';
import '../device/device_links.dart' show appLog;
import '../device/native_bridge.dart';
import '../guests/guest_server.dart';
import '../player/audio_handler.dart' show otherMusicActive;
import '../player/bootstrap.dart' show sereneEqualiser;
import '../player/focus_policy.dart' show mayStartAutomatically;
import '../player/log_safe.dart' show logReason;
import '../player/remote_link.dart';
import '../player/serene_player.dart';
import '../voice/voice.dart';
import 'auto_browse.dart';
import 'car_watch.dart';
import 'nightly.dart';

CarWatch? _car;
bool _started = false;

// ignore: experimental_member_use
bool _isBluetooth(AudioDevice d) => d.isOutput && (d.type == AudioDeviceType.bluetoothA2dp || d.type == AudioDeviceType.bluetoothSco);

/// Call once after start-up. A PC has only the other devices; anywhere else but
/// Android it does nothing. Never throws.
Future<void> startCarAndNight(SerenePlayer player) async {
  if (_started || !(SereneNative.onAndroid || isDesktop)) return;
  _started = true;
  try {
    final link = _remote ??= _makeRemoteLink(player);
    // Back on screen: the connection may need a moment first.
    _back ??= AppLifecycleListener(onResume: () => Timer(const Duration(seconds: 3), () => unawaited(link.ask())));
    unawaited(link.start());
    _logPhoneVolume();
  } catch (e) {
    appLog('[devices] not started: ${logReason(e)}');
  }
  if (!SereneNative.onAndroid) {
    DesktopNightly(
      read: (k) => api.getDeviceSetting(key: k),
      write: (k, v) => api.setDeviceSetting(key: k, valueJson: v),
      run: _lookAfter,
      playing: () => player.snapshot.playing,
      log: appLog,
    ).start();
    return;
  }
  try {
    final session = await AudioSession.instance;
    final car = _car = CarWatch(CarHost(
      connected: () async => {
        for (final d in await session.getDevices(includeInputs: false))
          if (_isBluetooth(d) && d.name.trim().isNotEmpty) d.name.trim(),
      },
      changes: session.devicesChangedEventStream,
      read: (k) => api.getDeviceSetting(key: k),
      write: (k, v) => api.setDeviceSetting(key: k, valueJson: v),
      setInCar: (v) => api.setInCar(inCar: v),
      playing: () => player.snapshot.playing,
      hasSong: () => player.snapshot.track != null,
      otherMusic: () async => !mayStartAutomatically(otherMusicActive: await otherMusicActive(player)),
      resume: player.play,
      playFresh: const AutoSource().playFresh,
      log: appLog,
    ));
    var was = player.snapshot.playing;
    player.snapshots.listen((s) {
      if (was && !s.playing) unawaited(car.notePlayed());
      was = s.playing;
    });
    await car.start();
  } catch (e) {
    appLog('[car] not watched: ${e.runtimeType}');
  }
  await Nightly(
    read: (k) => api.getDeviceSetting(key: k),
    run: _lookAfter,
    log: appLog,
  ).start();
}

/// Saves songs for tomorrow and mends the ones that stopped working.
Future<String> _lookAfter() async {
  final r = await api.runNightly();
  return '${r.saved} saved, ${r.checked} checked, ${r.repaired} repaired, ${r.stillBroken.length} still broken';
}

RemoteLink? _remote;
AppLifecycleListener? _back;

/// The other signed-in devices: see and control them, and be controlled.
/// The phone's own volume in the log, once it has settled: a sound that goes up
/// and down by itself is then known to come from there or not.
void _logPhoneVolume() {
  if (!SereneNative.onAndroid) return;
  Timer? soon;
  SereneNative.volumeKeys.stream.listen((_) {
    soon?.cancel();
    soon = Timer(const Duration(seconds: 1), () async {
      try {
        final v = await const SereneNative().call<double>('mediaVolume');
        if (v != null) appLog("[audio] the phone's volume is now ${(v * 100).round()}%");
      } catch (_) {}
    });
  });
}

RemoteLink _makeRemoteLink(SerenePlayer player) {
  const native = SereneNative();
  return RemoteLink(RemoteLinkHost(
    events: api.remoteEvents,
    report: (s) => api.remoteReport(state: s),
    hello: api.remoteHello,
    command: (id, a, v, song) => api.remoteCommand(deviceId: id, action: a, value: v, trackId: song),
    now: () => player.snapshot,
    snapshots: player.snapshots,
    play: player.play,
    pause: player.pause,
    next: player.next,
    previous: player.previous,
    // A PC has no media volume of its own to turn: Serene's is used.
    volume: () async => isDesktop ? player.userVolume : await native.call<double>('mediaVolume') ?? 1,
    setVolume: (v) => isDesktop ? player.setUserVolume(v) : native.call<void>('setMediaVolume', {'volume': v}),
    volumeKeys: SereneNative.volumeKeys.stream,
    seek: player.seek,
    setShuffle: (on) => api.setShuffle(on_: on),
    setRepeat: (m) => api.setRepeat(mode: m),
    sendQueue: (id, q) => api.remoteSendQueue(deviceId: id, queue: q),
    take: (q) => _takeOver(player, q),
    private: api.isPrivateSession,
    log: appLog,
  ));
}

Future<void> _takeOver(SerenePlayer player, api.RemoteQueue q) => takeOver(
  TakeOverHost(
    now: () => player.snapshot,
    snapshots: player.snapshots,
    playTracks: (ids, index, context) => api.playTracks(trackIds: ids, startIndex: index, context: context, shuffle: false),
    pause: player.pause,
    // Not a sign of where the good part of the song is.
    seek: (to) => player.seek(to, chosen: false),
    setShuffle: (on) => api.setShuffle(on_: on),
    setRepeat: (m) => api.setRepeat(mode: m),
  ),
  q,
);

class _FullSong implements FullSong {
  const _FullSong(this._player);
  final SerenePlayer _player;
  @override
  Future<void> playFullSong() => _player.playFullSong();
}

/// For `ProviderContainer(overrides: [..., ...coreHookOverrides(player)])`.
List<Override> coreHookOverrides(SerenePlayer player) => [
  voiceInputProvider.overrideWithValue(const PhoneVoiceInput()),
  equaliserProvider.overrideWith((_) => sereneEqualiser ?? const NoEqualiser()),
  guestServerProvider.overrideWithValue(phoneGuestServer),
  // Asked each time: the watch starts a moment after the first screen.
  carDevicesProvider.overrideWithValue(const _Car()),
  fullSongProvider.overrideWithValue(_FullSong(player)),
  remoteLinkProvider.overrideWithValue(() => _remote ??= _makeRemoteLink(player)),
];

class _Car implements CarDevices {
  const _Car();
  @override
  bool get available => SereneNative.onAndroid;
  @override
  Future<List<String>> names() async => await _car?.names() ?? const [];
  @override
  Future<bool> inCar() async => await _car?.inCar() ?? false;
}
