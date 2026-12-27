/// Log lines must never hold a full stream URL (it carries a token or a
/// signed link). These helpers cut a URL down to its host.
library;

import 'dart:io' show TlsException;

final _url = RegExp(r'''(?:https?|rtmps?|rtsp|ftp)://[^\s'")\]>}]+''', caseSensitive: false);
final _file = RegExp(r'''(?:file|content)://[^\s'")\]>}]*''', caseSensitive: false);

/// The host of [url], with the port when there is one (`127.0.0.1:41234`).
/// Empty when there is no host.
String urlHost(String url) {
  final u = Uri.tryParse(url.trim());
  if (u == null || u.host.isEmpty) return '';
  return u.hasPort ? '${u.host}:${u.port}' : u.host;
}

/// Why something failed, for the log: the error's first line, without its web
/// addresses, and short.
String logReason(Object e) {
  // A failed handshake says why only on its second line.
  final lines = '$e'.trim().split('\n');
  final said = logSafe(lines.take(e is TlsException ? 2 : 1).map((l) => l.trim()).join(' '));
  final text = said.isEmpty ? '${e.runtimeType}' : said;
  return text.length <= 200 ? text : '${text.substring(0, 200)}…';
}

/// [text] with every URL replaced by `scheme://host[:port]/…`: no path, no
/// query, no token. Text without a URL is returned as it is. Local file links
/// become `file://…`.
String logSafe(String text) {
  var out = text.replaceAllMapped(_url, (m) {
    var raw = m[0]!;
    // Sentence punctuation after a URL is not part of it.
    var tail = '';
    while (raw.isNotEmpty && '.,;:!?'.contains(raw[raw.length - 1])) {
      tail = raw[raw.length - 1] + tail;
      raw = raw.substring(0, raw.length - 1);
    }
    final u = Uri.tryParse(raw);
    final host = urlHost(raw);
    if (u == null || host.isEmpty) return '${u?.scheme ?? 'url'}://…$tail';
    final more = u.path.isNotEmpty && u.path != '/' || u.hasQuery || u.hasFragment;
    return '${u.scheme}://$host${more ? '/…' : ''}$tail';
  });
  out = out.replaceAll(_file, 'file://…');
  return out;
}
