/// Downloads a release file inside the app (plain `dart:io`, no package) and checks it.
library;

import 'dart:async';
import 'dart:io';

import 'sha256.dart';

/// Thrown when the person cancels.
class DownloadCancelled implements Exception {
  const DownloadCancelled();
}

/// A download that fails a check or can't finish. [message] is one plain line.
class DownloadFailure implements Exception {
  const DownloadFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Lets the caller stop a download part-way.
class DownloadCancel {
  bool _done = false;
  void Function()? _onCancel;
  bool get isCancelled => _done;
  void cancel() {
    if (_done) return;
    _done = true;
    _onCancel?.call();
  }
}

/// Saves [url] to [dest], reporting bytes as they arrive. Swapped for a fake in tests.
typedef ApkDownloader = Future<void> Function(
  Uri url,
  File dest, {
  required void Function(int received, int? total) onProgress,
  required DownloadCancel cancel,
});

/// The real downloader: HTTPS GET following redirects (GitHub hands files to a CDN).
Future<void> httpDownload(
  Uri url,
  File dest, {
  required void Function(int received, int? total) onProgress,
  required DownloadCancel cancel,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  cancel._onCancel = () => client.close(force: true);
  IOSink? out;
  try {
    if (cancel.isCancelled) throw const DownloadCancelled();
    final req = await client.getUrl(url).timeout(const Duration(seconds: 15));
    req.headers.set(HttpHeaders.userAgentHeader, 'serene-music');
    req.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
    final res = await req.close().timeout(const Duration(seconds: 20));
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw DownloadFailure(res.statusCode == 404 ? 'The update file was not found' : 'The download failed (${res.statusCode})');
    }
    final total = res.contentLength >= 0 ? res.contentLength : null;
    await dest.parent.create(recursive: true);
    out = dest.openWrite();
    var got = 0;
    final watch = Stopwatch()..start();
    var lastTick = -1000;
    await for (final chunk in res.timeout(const Duration(seconds: 30))) {
      if (cancel.isCancelled) throw const DownloadCancelled();
      out.add(chunk);
      got += chunk.length;
      if (watch.elapsedMilliseconds - lastTick >= 80) {
        lastTick = watch.elapsedMilliseconds;
        onProgress(got, total);
      }
    }
    await out.flush();
    await out.close();
    out = null;
    onProgress(got, total);
  } on DownloadCancelled {
    rethrow;
  } on DownloadFailure {
    rethrow;
  } catch (e) {
    if (cancel.isCancelled) throw const DownloadCancelled();
    if (e is TimeoutException) throw const DownloadFailure('The download stopped. Check your connection and try again');
    if (e is SocketException || e is HttpException || e is HandshakeException) throw const DownloadFailure('No connection. Check your internet and try again');
    rethrow;
  } finally {
    cancel._onCancel = null;
    try {
      await out?.close();
    } catch (_) {}
    client.close(force: true);
  }
}

/// Checks the saved file against the size GitHub reports and the sha256, if known.
/// Throws [DownloadFailure] with a plain line when something is off.
Future<void> verifyDownload(File f, {int? expectedSize, String? expectedSha256}) async {
  final len = await f.length();
  if (len == 0) throw const DownloadFailure('The download was empty. Try again');
  if (expectedSize != null && len != expectedSize) {
    throw const DownloadFailure('The download was incomplete. Try again');
  }
  if (expectedSha256 != null && expectedSha256.isNotEmpty) {
    final got = await sha256OfFile(f);
    if (got != expectedSha256.toLowerCase()) {
      throw const DownloadFailure("The file didn't match its checksum, so it was not installed");
    }
  }
}
