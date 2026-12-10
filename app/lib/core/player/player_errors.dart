/// Player error messages that are not a stream failure.
library;

/// mpv says this when a side file it found next to the song (a `.lrc` lyrics
/// file, a cover, a subtitle) can't be opened. The song itself plays fine, so
/// it must never count as a stream failure.
bool isIgnorablePlayerError(String message) =>
    message.toLowerCase().contains('can not open external file');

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
