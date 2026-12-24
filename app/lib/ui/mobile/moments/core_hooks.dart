/// The few things these screens need from app/lib/core that are being made
/// elsewhere (voice typing, equaliser, Pass the aux, car devices, the full
/// song). Each is a small interface with a provider whose default says "not
/// available"; the app overrides the providers with the real ones.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Voice typing.
abstract class VoiceInput {
  bool get available;

  /// What was said, or null when nothing was heard or it was cancelled.
  Future<String?> listenOnce();
}

class NoVoiceInput implements VoiceInput {
  const NoVoiceInput();
  @override
  bool get available => false;
  @override
  Future<String?> listenOnce() async => null;
}

final voiceInputProvider = Provider<VoiceInput>((_) => const NoVoiceInput());

/// What the phone's equaliser offers.
class EqualiserInfo {
  const EqualiserInfo({required this.bandsHz, required this.presets, this.minDb = -12, this.maxDb = 12});

  /// Centre of each band, lowest first.
  final List<int> bandsHz;

  /// Name to gain per band (dB), in the order to show them.
  final Map<String, List<double>> presets;
  final double minDb;
  final double maxDb;
}

abstract class Equaliser {
  bool get available;
  Future<EqualiserInfo> info();

  /// Applies at once. [preset] is null when the bands were set by hand.
  Future<void> apply({required bool enabled, String? preset, required List<double> gains});
}

class NoEqualiser implements Equaliser {
  const NoEqualiser();
  @override
  bool get available => false;
  @override
  Future<EqualiserInfo> info() async => const EqualiserInfo(bandsHz: [], presets: {});
  @override
  Future<void> apply({required bool enabled, String? preset, required List<double> gains}) async {}
}

final equaliserProvider = Provider<Equaliser>((_) => const NoEqualiser());

/// Pass the aux: a small web page on this phone that guests open to add songs.
abstract class GuestServer {
  bool get available;
  Future<void> start();
  Future<void> stop();

  /// The address guests open, or null when the phone has no network they can reach.
  Future<String?> url();
  Future<bool> isOn();
}

class NoGuestServer implements GuestServer {
  const NoGuestServer();
  @override
  bool get available => false;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  Future<String?> url() async => null;
  @override
  Future<bool> isOn() async => false;
}

final guestServerProvider = Provider<GuestServer>((_) => const NoGuestServer());

/// Car Bluetooth.
abstract class CarDevices {
  bool get available;

  /// Names of the Bluetooth devices this phone knows.
  Future<List<String>> names();

  /// True while connected to one of the chosen cars.
  Future<bool> inCar();
}

class NoCarDevices implements CarDevices {
  const NoCarDevices();
  @override
  bool get available => false;
  @override
  Future<List<String>> names() async => const [];
  @override
  Future<bool> inCar() async => false;
}

final carDevicesProvider = Provider<CarDevices>((_) => const NoCarDevices());

/// "Play the full song": go back to 0:00. Null means seek the player there.
abstract class FullSong {
  Future<void> playFullSong();
}

final fullSongProvider = Provider<FullSong?>((_) => null);
