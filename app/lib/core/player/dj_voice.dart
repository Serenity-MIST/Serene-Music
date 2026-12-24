/// The DJ's short spoken line between two songs. It is asked for while the old
/// song still plays; a line that isn't ready when the next song starts is
/// dropped. Nothing here ever holds up the music.
library;

import 'dart:async';

class DjVoice {
  DjVoice({
    required this.line,
    required this.speak,
    required this.stopSpeaking,
    required this.duck,
    required this.log,
    this.atMost = const Duration(seconds: 20),
  });

  /// The core's line before [nextId], or null.
  final Future<String?> Function(String? currentId, String nextId) line;
  final Future<bool> Function(String text) speak;
  final Future<void> Function() stopSpeaking;

  /// Lowers the music while speaking.
  final void Function(bool on) duck;
  final void Function(String line) log;

  /// The music comes back up after this, whatever the voice does.
  final Duration atMost;

  String? _nextId;
  String? _text;
  int _run = 0;
  bool _speaking = false;

  /// The next song is known: ask for the line (once per song).
  void onNext(String? currentId, String nextId) {
    if (_nextId == nextId) return;
    _nextId = nextId;
    _text = null;
    final run = ++_run;
    unawaited(() async {
      try {
        final t = (await line(currentId, nextId))?.trim();
        if (run == _run && t != null && t.isNotEmpty) _text = t;
      } catch (_) {}
    }());
  }

  /// [trackId] started by itself.
  Future<void> onAdvanced(String trackId) async {
    final text = _nextId == trackId ? _text : null;
    _nextId = null;
    _text = null;
    final run = ++_run; // a line still on its way is too late now
    if (text == null) return;
    log('[dj] speaking');
    _speaking = true;
    duck(true);
    try {
      await speak(text).timeout(atMost, onTimeout: () {
        // Only this line: a newer one may be speaking by now.
        if (_speaking && run == _run) unawaited(stopSpeaking().catchError((Object _) {}));
        return false;
      });
    } catch (e) {
      log('[dj] no voice: ${e.runtimeType}');
    }
    if (_speaking && run == _run) _quiet();
  }

  void _quiet() {
    _speaking = false;
    duck(false);
  }

  /// Paused, skipped, or another song chosen.
  void stop() {
    _run++;
    _nextId = null;
    _text = null;
    if (!_speaking) return;
    _quiet();
    unawaited(stopSpeaking().catchError((Object _) {}));
  }
}
