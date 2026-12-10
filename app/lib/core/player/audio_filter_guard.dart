/// The phone's libmpv ffmpeg may have no usable lavfi audio filters, so an
/// `af` string (balance, skip silence) can fail to start with "Audio filter
/// initialized failed!". That is never the song's fault: play on without the
/// filter. Pure helpers, so tests need no player.
library;

/// Does this mpv/media_kit error text say an audio filter could not start?
bool isAudioFilterError(String message) {
  final m = message.toLowerCase();
  if (m.contains('audio filter initialized failed')) return true;
  if (m.contains('audio filter') && (m.contains('fail') || m.contains('error'))) return true;
  if (m.contains('failed to create filter') || m.contains('error initializing filter')) return true;
  if (m.contains('error reinitializing filters') || m.contains('failed to initialize filter')) return true;
  return false;
}

/// The parts of an `af` string (mpv separates filters with commas; ours
/// never hold a comma inside one).
List<String> afParts(String af) => [for (final p in af.split(',')) if (p.trim().isNotEmpty) p.trim()];

/// Filters that failed this session: never set again.
class UnsupportedFilters {
  final Set<String> _bad = {};

  bool get isEmpty => _bad.isEmpty;

  /// [af] failed. Which of its parts did it is unknown, so all of them are
  /// marked (the song then plays with none of them).
  void mark(String af) => _bad.addAll(afParts(af));

  bool isUnsupported(String part) => _bad.contains(part.trim());

  /// [af] without the parts marked unsupported.
  String strip(String af) => afParts(af).where((p) => !_bad.contains(p)).join(',');
}

/// At most one reopen per song for a filter error, so a filter that still
/// fails can never loop.
class FilterReopenGuard {
  String? _last;

  /// True the first time for [trackId] since [reset]; false after.
  bool shouldReopen(String trackId) {
    if (_last == trackId) return false;
    _last = trackId;
    return true;
  }

  /// A new song was opened.
  void reset() => _last = null;
}
