/// The equaliser of the PC app. Windows has none of its own to borrow, so the
/// player's sound engine does it: one filter for each band.
library;

import '../player/eq_controller.dart';
import '../player/serene_player.dart';

const pcEqBands = [60, 230, 910, 3600, 14000];

/// The engine's words for [gains] (dB, lowest band first). Empty when nothing changes.
/// Everything is turned down by the biggest boost first, or loud songs would crackle.
String eqFilter(List<double> gains) {
  if (gains.every((g) => g.abs() < 0.05)) return '';
  final most = gains.fold<double>(0, (a, b) => a > b ? a : b);
  return [
    if (most > 0) 'lavfi-volume=volume=-${most.toStringAsFixed(1)}dB',
    for (var i = 0; i < gains.length && i < pcEqBands.length; i++)
      if (gains[i].abs() >= 0.05) 'equalizer=f=${pcEqBands[i]}:t=o:w=2:g=${gains[i].toStringAsFixed(1)}',
  ].join(',');
}

class DesktopEqCalls extends EqCalls {
  const DesktopEqCalls(this._player);
  final SerenePlayer _player;
  @override
  bool get available => true;
  @override
  Future<int> session() async => 1;
  @override
  Future<Map<Object?, Object?>?> info() async => {'bandsHz': pcEqBands, 'minDb': -12, 'maxDb': 12};
  @override
  Future<bool> apply(bool enabled, List<double> gains) => _player.setEqualiserFilter(enabled ? eqFilter(gains) : '');
}

/// The PC's way out for the sound needs no change.
class DesktopEqOutput implements EqOutput {
  const DesktopEqOutput();
  @override
  Future<bool> useSession(int session) async => true;
}
