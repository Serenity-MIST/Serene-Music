/// The phone does this work at night, woken by Android. A PC does it once a day
/// while Serene is open and quiet, if it was switched on.
library;

import 'dart:async';

import '../car/nightly.dart' show nightlyKey;
import '../player/player_prefs.dart' show parseBoolSetting;

const pcNightlyLastKey = 'pc_nightly_last';

class DesktopNightly {
  DesktopNightly({required this.read, required this.write, required this.run, required this.playing, required this.log, this.now = DateTime.now});
  final Future<String?> Function(String key) read;
  final Future<void> Function(String key, String json) write;

  /// The core's work; the text is for the log.
  final Future<String> Function() run;
  final bool Function() playing;
  final void Function(String line) log;
  final DateTime Function() now;
  bool _running = false;

  /// Looks every quarter of an hour, the first time after one, so it never slows the start.
  Timer start() => Timer.periodic(const Duration(minutes: 15), (_) => unawaited(check()));

  /// True when the work was done now.
  Future<bool> check() async {
    if (_running || playing()) return false;
    _running = true;
    try {
      if (!parseBoolSetting(await read(nightlyKey), false)) return false;
      final last = int.tryParse(await read(pcNightlyLastKey) ?? '') ?? 0;
      final t = now().millisecondsSinceEpoch;
      if (t - last < const Duration(hours: 20).inMilliseconds) return false;
      // Written first: work that fails is tried again tomorrow, not every quarter of an hour.
      await write(pcNightlyLastKey, '$t');
      log('[daily] ${await run()}');
      return true;
    } catch (e) {
      log('[daily] failed: ${e.runtimeType}');
      return false;
    } finally {
      _running = false;
    }
  }
}
