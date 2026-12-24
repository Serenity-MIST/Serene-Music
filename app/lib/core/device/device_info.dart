import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Battery and storage facts for streaming quality and download decisions.
class SereneDevice {
  const SereneDevice();

  static const channel = MethodChannel('music.serene/device');

  Future<bool> isCharging() async =>
      await channel.invokeMethod<bool>('isCharging') ?? false;

  /// Does this connection cost data? True for a phone's hotspot, which looks
  /// like Wi-Fi. False when it can't be asked.
  Future<bool> isMetered() async {
    try {
      return await channel.invokeMethod<bool>('isMetered') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Free bytes on the app's storage, or null if unknown.
  Future<int?> freeBytes() async =>
      (await channel.invokeMethod<num>('freeBytes'))?.toInt();
}

final sereneDeviceProvider = Provider<SereneDevice>(
  (ref) => const SereneDevice(),
);
