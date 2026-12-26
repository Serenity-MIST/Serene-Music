/// What URL the player really opens for a stream, and what a connection
/// probe looks at. Pure, so tests need no bridge and no media_kit.
///
/// The core's local relay (`relayUrl`) gives a `http://127.0.0.1:...` address
/// that saves the song while it plays. The player opens that, but everything
/// about connection trouble keeps looking at the ORIGINAL stream's host.
library;

import 'dart:async';
import 'dart:io';

import 'network_wait.dart' show isLocalUrl;

/// Asks the core for the relay URL of a stream.
typedef RelayCall = Future<String> Function();

/// The core can spend up to 15 s on one source request, and a next song first
/// lets the one playing load its start (up to 8 s); give up a second later.
const relayTimeout = Duration(seconds: 24);

/// An address nothing answers on (debug network-drop hook only).
const unreachableUrl = 'http://10.255.255.1/serene-network-drop.mp3';

class OpenTarget {
  const OpenTarget(this.url, this.headers);
  final String url;
  final Map<String, String> headers;
}

/// Picks what to open. Files stay as they are. Then the network-drop hook
/// ([dropping]: unreachable address, no relay), then [overridden] (test tones:
/// the url and headers are already changed, no relay), then the relay.
/// The relay falls back to the direct link on a throw or after [timeout].
/// Headers stay only while the url is still the source's.
Future<OpenTarget> chooseOpenTarget({
  required String url,
  required Map<String, String> headers,
  required bool overridden,
  required bool dropping,
  required RelayCall relay,
  void Function(String line)? log,
  Duration timeout = relayTimeout,
}) async {
  if (isLocalUrl(url)) return OpenTarget(url, headers);
  if (dropping) return const OpenTarget(unreachableUrl, {});
  if (overridden) return OpenTarget(url, headers);
  try {
    final r = await relay().timeout(timeout);
    if (r.isEmpty || r == url) return OpenTarget(url, headers);
    return OpenTarget(r, const {});
  } catch (_) {
    log?.call('[player] relay unavailable, direct link');
    return OpenTarget(url, headers);
  }
}

/// The HTTP status [url] answers for its first byte, or null when it can't be
/// reached in 4 s or isn't http(s).
Future<int?> probeLinkStatus(String url, Map<String, String> headers) async {
  final uri = Uri.tryParse(url);
  if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https')) return null;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
  try {
    final req = await client.getUrl(uri).timeout(const Duration(seconds: 4));
    // Ask the way the player and the core do (no made-up user agent, a real
    // piece of the song): YouTube answered a smaller, differently signed
    // request for links it refused them, and the refusal was taken for a bad
    // signal (24 Dec log). Only the status is read, not the piece.
    req.headers.removeAll(HttpHeaders.userAgentHeader);
    headers.forEach(req.headers.set);
    req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-262143');
    final res = await req.close().timeout(const Duration(seconds: 4));
    return res.statusCode;
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Is [url] the relay's own loopback address?
bool isLoopbackUrl(String? url) {
  final host = Uri.tryParse(url ?? '')?.host ?? '';
  return host == '127.0.0.1' || host == 'localhost' || host == '::1' || host == '[::1]';
}

/// Where a "is the network really usable?" probe connects: the ORIGINAL
/// stream's host and port. Null = nothing to probe (no host, a file, or a
/// loopback address, which would say "online" whatever the network does).
({String host, int port})? probeTarget(String? originalUrl) {
  if (originalUrl == null || isLocalUrl(originalUrl) || isLoopbackUrl(originalUrl)) {
    return null;
  }
  final uri = Uri.tryParse(originalUrl);
  if (uri == null || uri.host.isEmpty) return null;
  final port = uri.hasPort ? uri.port : (uri.scheme == 'http' ? 80 : 443);
  return (host: uri.host, port: port);
}
