/// Player error messages that are not a stream failure.
library;

/// mpv says this when a side file it found next to the song (a `.lrc` lyrics
/// file, a cover, a subtitle) can't be opened. The song itself plays fine, so
/// it must never count as a stream failure.
bool isIgnorablePlayerError(String message) =>
    message.toLowerCase().contains('can not open external file');

/// mpv could not move to a place in this stream ("Cannot seek in this
/// stream.", then "You can force it with '--force-seekable=yes'."). It says
/// nothing against the link: mpv plays on from where it was, which is the
/// beginning when the song was opened at a saved place.
bool isCannotSeekError(String message) {
  final m = message.toLowerCase();
  return m.contains('cannot seek in this') || m.contains('--force-seekable');
}

/// Files that sit beside a song (lyrics, tags, pictures, part files) are
/// never audio. A song's file path must never be one of them: refuse to open
/// it. The query string is ignored; the check is case-insensitive.
bool isNotPlayableSidecar(String url) {
  var u = url;
  final cut = u.indexOf(RegExp(r'[?#]'));
  if (cut >= 0) u = u.substring(0, cut);
  u = u.toLowerCase();
  for (final ext in const ['.lrc', '.txt', '.part', '.json', '.jpg', '.png']) {
    if (u.endsWith(ext)) return true;
  }
  return false;
}

/// `host` or `host:port` of an http(s) or file URL; null when it has none.
String? _hostKey(String? url) {
  if (url == null) return null;
  final u = Uri.tryParse(url);
  if (u == null || u.host.isEmpty) return null;
  return u.hasPort ? '${u.host}:${u.port}' : u.host;
}

/// Does this player error name the preloaded (next) song's address and not
/// the playing song's? mpv reports the next entry's open failure on the same
/// error stream, so without this the playing song (often a phone copy) is
/// blamed and retried while it plays fine.
bool errorIsForPreloaded(String message, {String? current, String? preloaded}) {
  final next = _hostKey(preloaded);
  if (next == null) return false;
  final m = message.toLowerCase();
  if (!m.contains(next.toLowerCase())) return false;
  final now = _hostKey(current);
  if (now == null) return true;
  if (now != next) return !m.contains(now.toLowerCase());
  // Same relay host and port: only the path tells them apart.
  final np = Uri.tryParse(preloaded!)?.path ?? '';
  return np.isNotEmpty && m.contains(np.toLowerCase());
}

/// An HTTP answer that means the link itself is dead or refused (expired,
/// forbidden, gone), not that the connection is down: another link or source
/// is needed, waiting for signal never helps.
bool isRefusedLinkStatus(int? status) =>
    status != null && status >= 400 && status < 500 && status != 408 && status != 429;
