/// mpv options that depend on where the song comes from. Pure: the player
/// asks, then sets what it is told.
library;

import 'network_wait.dart' show isLocalUrl;

/// A file on the phone, or anything else (streams, the relay's loopback URL).
enum OpenKind { local, network }

OpenKind openKindOf(String url) => isLocalUrl(url) ? OpenKind.local : OpenKind.network;

/// Format probing caps. A saved file is read from disk at once, so a smaller
/// cap saves time; a stream may need the full probe to recognise its format
/// (webm/opus), so it gets mpv's default probe size (5000000); an
/// analyzeduration of 0 means the default.
const _local = {
  'demuxer-lavf-probesize': '262144',
  'demuxer-lavf-analyzeduration': '0.5',
};
const _network = {
  'demuxer-lavf-probesize': '5000000',
  'demuxer-lavf-analyzeduration': '0',
};

Map<String, String> openOptionsFor(OpenKind kind) =>
    kind == OpenKind.local ? _local : _network;

/// Remembers which set mpv has, so a property is only set when the kind of
/// the next file differs (the common case, same kind again, costs nothing).
/// Options are read when a file is opened, so changing them never disturbs
/// the song already playing.
class OpenOptionSwitcher {
  OpenKind? _kind;

  /// The options to set before opening [url], or null when mpv already has
  /// them.
  Map<String, String>? change(String url) {
    final k = openKindOf(url);
    if (k == _kind) return null;
    _kind = k;
    return openOptionsFor(k);
  }
}
