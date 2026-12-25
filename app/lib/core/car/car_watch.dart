/// Knows when the phone is connected to the person's car, tells the core (so
/// "in the car" can be found later) and, when asked to, starts the music.
///
/// Android gives the names of connected sound devices without a permission,
/// but not which of them is a car. So the person marks their car once: device
/// setting `car_devices` (a list of names). Names seen are kept in
/// `car_seen_devices`. `car_autoplay` (default false) starts the music.
library;

import 'dart:async';
import 'dart:convert';

import '../../ui/mobile/moments/core_hooks.dart' show CarDevices;
import '../player/player_prefs.dart' show parseBoolSetting;

const carDevicesKey = 'car_devices';
const carSeenKey = 'car_seen_devices';
const carAutoplayKey = 'car_autoplay';
const lastPlayedKey = 'car_last_played_ms';

/// A song that stopped longer ago than this is not carried on in the car.
const resumeWithin = Duration(hours: 6);

enum CarStart { nothing, resume, fresh }

/// What to do when the car connects.
CarStart planCarStart({
  required bool enabled,
  required bool playing,
  required bool otherMusic,
  required bool hasSong,
  required DateTime? lastPlayed,
  required DateTime now,
}) {
  if (!enabled || playing || otherMusic) return CarStart.nothing;
  final recent = lastPlayed != null && now.difference(lastPlayed) < resumeWithin;
  return hasSong && recent ? CarStart.resume : CarStart.fresh;
}

/// What the watch needs from the phone and the player; faked in tests.
class CarHost {
  const CarHost({
    required this.connected,
    required this.changes,
    required this.read,
    required this.write,
    required this.setInCar,
    required this.playing,
    required this.hasSong,
    required this.otherMusic,
    required this.resume,
    required this.playFresh,
    required this.log,
  });

  /// Names of the Bluetooth sound devices connected now.
  final Future<Set<String>> Function() connected;

  /// Fires when a device came or went.
  final Stream<void> changes;
  final Future<String?> Function(String key) read;
  final Future<void> Function(String key, String json) write;
  final Future<void> Function(bool inCar) setInCar;
  final bool Function() playing;
  final bool Function() hasSong;
  final Future<bool> Function() otherMusic;
  final Future<void> Function() resume;

  /// Plays what fits driving. False when there was nothing.
  final Future<bool> Function() playFresh;
  final void Function(String line) log;
}

class CarWatch implements CarDevices {
  CarWatch(this.host, {this.settle = const Duration(seconds: 2), DateTime Function()? now}) : _now = now ?? DateTime.now;

  final CarHost host;

  /// The car needs a moment before it plays sound, and its own play button
  /// often comes in just after it connects.
  final Duration settle;
  final DateTime Function() _now;

  StreamSubscription<void>? _sub;
  bool? _inCar;
  Set<String> _here = {};
  Future<void> _chain = Future.value();

  @override
  bool get available => true;

  Future<void> start() async {
    _sub = host.changes.listen((_) => _look(first: false), onError: (Object _) {});
    await _look(first: true);
  }

  Future<void> stop() async => _sub?.cancel();

  Future<void> _look({required bool first}) => _chain = _chain.then((_) => _check(first)).catchError((Object e) {
    host.log('[car] ${e.runtimeType}');
  });

  Future<List<String>> _list(String key) async {
    try {
      final raw = await host.read(key);
      final v = raw == null ? null : jsonDecode(raw);
      return v is List ? v.whereType<String>().toList() : const [];
    } catch (_) {
      return const [];
    }
  }

  Future<void> _check(bool first) async {
    final here = await host.connected();
    final came = here.difference(_here);
    _here = here;
    if (came.isNotEmpty) {
      final seen = await _list(carSeenKey);
      final all = [...came.where((n) => !seen.contains(n)), ...seen];
      if (all.length != seen.length) await host.write(carSeenKey, jsonEncode(all.take(20).toList()));
    }
    final cars = (await _list(carDevicesKey)).toSet();
    final now = here.any(cars.contains);
    if (now == _inCar) return;
    final known = _inCar != null;
    _inCar = now;
    if (!known && !now) {
      // Closed in the car last time: that drive is over.
      try {
        await host.setInCar(false);
      } catch (_) {}
      return;
    }
    // No names in the log: a car's name can hold a person's.
    host.log(now ? '[car] connected to the car' : '[car] the car is gone');
    try {
      await host.setInCar(now);
    } catch (_) {}
    // Opening Serene while already in the car is not the car connecting.
    if (now && !first && came.any(cars.contains)) unawaited(_maybePlay());
  }

  Future<void> _maybePlay() async {
    try {
      if (!parseBoolSetting(await host.read(carAutoplayKey), false)) return;
      await Future<void>.delayed(settle);
      if (_inCar != true) return;
      final raw = int.tryParse(await host.read(lastPlayedKey) ?? '');
      final plan = planCarStart(
        enabled: true,
        playing: host.playing(),
        otherMusic: await host.otherMusic(),
        hasSong: host.hasSong(),
        lastPlayed: raw == null ? null : DateTime.fromMillisecondsSinceEpoch(raw),
        now: _now(),
      );
      switch (plan) {
        case CarStart.nothing:
          host.log('[car] not starting: something plays already');
        case CarStart.resume:
          host.log('[car] carrying on with the last song');
          await host.resume();
        case CarStart.fresh:
          host.log('[car] starting music for the drive');
          if (!await host.playFresh() && host.hasSong()) await host.resume();
      }
    } catch (e) {
      host.log('[car] could not start: ${e.runtimeType}');
    }
  }

  /// The songs stopped: remembered so the car knows whether to carry on.
  Future<void> notePlayed() async {
    try {
      await host.write(lastPlayedKey, '${_now().millisecondsSinceEpoch}');
    } catch (_) {}
  }

  @override
  Future<List<String>> names() async {
    var here = _here;
    try {
      here = await host.connected();
    } catch (_) {}
    return {...here, ...await _list(carSeenKey)}.toList();
  }

  @override
  Future<bool> inCar() async {
    // The person may have marked the car just now.
    await _look(first: false);
    return _inCar ?? false;
  }
}
