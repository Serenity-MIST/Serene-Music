/// mpv options that depend on where the song comes from. Pure: the player
/// asks, then sets what it is told.
library;

import 'network_wait.dart' show isLocalUrl;
import 'open_target.dart' show isLoopbackUrl;

/// A file on the phone, the core's relay on this phone, or a source's own link.
enum OpenKind { local, relay, network }

OpenKind openKindOf(String url) {
  if (isLocalUrl(url)) return OpenKind.local;
  return isLoopbackUrl(url) ? OpenKind.relay : OpenKind.network;
}

/// Format probing caps. A saved file is read from disk at once, so a smaller
/// cap saves time; a stream may need the full probe to recognise its format
/// (webm/opus), so it gets mpv's default probe size (5000000); an
/// analyzeduration of 0 means the default.
const _local = {
  'demuxer-lavf-probesize': '262144',
  'demuxer-lavf-analyzeduration': '0.5',
  'network-timeout': '30',
};

/// media_kit gives up on a silent address after 5 s. The relay is on this
/// phone and says so itself when a source fails; silence only means a slow
/// signal. Songs that were still coming in were dropped at 5 s and started
/// over (7 times in the 26 Dec log). The player's own 20 s watch still applies.
const _relay = {
  'demuxer-lavf-probesize': '5000000',
  'demuxer-lavf-analyzeduration': '0',
  'network-timeout': '30',
};
const _network = {
  'demuxer-lavf-probesize': '5000000',
  'demuxer-lavf-analyzeduration': '0',
  'network-timeout': '5',
};

Map<String, String> openOptionsFor(OpenKind kind) => switch (kind) {
      OpenKind.local => _local,
      OpenKind.relay => _relay,
      OpenKind.network => _network,
    };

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
