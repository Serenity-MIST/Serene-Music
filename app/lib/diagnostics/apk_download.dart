/// Downloads a release file inside the app (plain `dart:io`, no package) and checks it.
/// A download cut off by a bad connection carries on from where it was.
library;

import 'dart:async';
import 'dart:convert';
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

/// Lets the caller stop a download part-way, and hear why it is waiting.
class DownloadCancel {
  DownloadCancel({this.onNote});

  /// One plain line while the download waits ("Waiting for the network"), null
  /// when it moves again.
  final void Function(String? note)? onNote;
  String? _note;
  void note(String? line) {
    if (line == _note || _done) return;
    _note = line;
    onNote?.call(line);
  }

  bool _done = false;
  bool _keep = false;
  void Function()? _onCancel;
  bool get isCancelled => _done;

  /// Stops it. With [keepPart] the next try carries on from here.
  void cancel({bool keepPart = false}) {
    if (_done) return;
    _done = true;
    _keep = keepPart;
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

/// What the server said about the file that is part-way here, so the rest is
/// only added when it is still the same file.
class _Partial {
  _Partial(File dest) : file = File('${dest.path}.part'), info = File('${dest.path}.part.json');
  final File file;
  final File info;
  String? url;

  /// ETag, or Last-Modified when there is no strong ETag. Null = can't continue.
  String? validator;
  int? total;

  Future<int> load(String wanted) async {
    try {
      final m = jsonDecode(await info.readAsString()) as Map<String, dynamic>;
      if (m['url'] == wanted && m['validator'] is String && await file.exists()) {
        validator = m['validator'] as String;
        total = m['total'] as int?;
        final have = await file.length();
        if (total == null || have <= total!) return have;
      }
    } catch (_) {
      // No earlier part, or it can't be read.
    }
    await delete();
    return 0;
  }

  Future<void> save() => info.writeAsString(jsonEncode({'url': url, 'validator': validator, 'total': total}), flush: true);

  Future<void> delete() async {
    validator = null;
    total = null;
    for (final f in [file, info]) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  /// Parts of other (older) files in the same folder are never needed again.
  Future<void> tidyOthers() async {
    try {
      await for (final e in file.parent.list()) {
        final p = e.path;
        if (e is File && (p.endsWith('.part') || p.endsWith('.part.json')) && p != file.path && p != info.path) await e.delete();
      }
    } catch (_) {}
  }
}

/// Is part of [url] here, from a download of [dest] that was cut off?
Future<bool> hasPartOf(File dest, String url) async {
  try {
    final m = jsonDecode(await File('${dest.path}.part.json').readAsString()) as Map<String, dynamic>;
    return m['url'] == url && await File('${dest.path}.part').exists();
  } catch (_) {
    return false;
  }
}

/// The connection failed in a way that may pass: try again.
class _TryAgain implements Exception {
  const _TryAgain(this.line, this.why);
  final String line;

  /// For the log: the kind of error only, never a link.
  final String why;
}

const _offline = 'No connection. Check your internet and try again';
const _stalled = 'The download stopped. Check your connection and try again';

/// The real downloader: HTTPS GET following redirects (GitHub hands files to a CDN).
///
/// The bytes go to `<dest>.part`. When the connection breaks it waits a little
/// and asks only for the rest, for up to [giveUpAfter] without any new bytes.
/// The part stays after giving up, so Retry carries on too; cancelling removes it.
Future<void> httpDownload(
  Uri url,
  File dest, {
  required void Function(int received, int? total) onProgress,
  required DownloadCancel cancel,
  Duration giveUpAfter = const Duration(minutes: 10),
  Duration firstWait = const Duration(seconds: 1),
  Duration idle = const Duration(seconds: 15),
  void Function(String line)? log,
}) async {
  final cancelled = Completer<void>();
  HttpClient? client;
  cancel._onCancel = () {
    if (!cancelled.isCompleted) cancelled.complete();
    client?.close(force: true);
  };
  await dest.parent.create(recursive: true);
  final part = _Partial(dest);
  try {
    await part.tidyOthers();
    var best = await part.load('$url');
    part.url = '$url';
    var spent = Duration.zero; // time without new bytes
    var wait = firstWait;
    while (true) {
      if (cancel.isCancelled) throw const DownloadCancelled();
      final watch = Stopwatch()..start();
      final c = client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 15)
        ..autoUncompress = false;
      try {
        await _fetchRest(c, url, part, onProgress, cancel, idle);
        await part.file.rename(dest.path);
        await part.delete();
        return;
      } on _TryAgain catch (e) {
        if (cancel.isCancelled) throw const DownloadCancelled();
        final have = await part.file.exists() ? await part.file.length() : 0;
        if (have > best) {
          best = have;
          spent = Duration.zero;
          wait = firstWait;
        } else {
          // Counted in tries, not by the clock: while the app is hidden it may be
          // frozen for an hour, and that must not use up the ten minutes.
          final took = watch.elapsed;
          spent += (took < const Duration(minutes: 1) ? took : const Duration(minutes: 1)) + wait;
        }
        if (spent >= giveUpAfter) throw DownloadFailure(e.line);
        cancel.note('Waiting for the network');
        log?.call('connection broke (${e.why}) at ${(have / (1024 * 1024)).toStringAsFixed(1)} MB, again in ${wait.inSeconds} s');
        await Future.any([Future<void>.delayed(wait), cancelled.future]);
        if (wait < const Duration(seconds: 8)) wait *= 2;
      } finally {
        c.close(force: true);
      }
    }
  } on DownloadCancelled {
    if (!cancel._keep) await part.delete();
    rethrow;
  } on FileSystemException catch (e) {
    if (e.osError?.errorCode == 28) throw const DownloadFailure('There is not enough space for the update');
    rethrow;
  } finally {
    cancel._onCancel = null;
  }
}

/// One request for what is still missing, added to the part.
Future<void> _fetchRest(
  HttpClient client,
  Uri url,
  _Partial part,
  void Function(int, int?) onProgress,
  DownloadCancel cancel,
  Duration idle,
) async {
  var have = part.validator != null && await part.file.exists() ? await part.file.length() : 0;
  if (have > 0 && have == part.total) return; // it was only the last step that was missed
  IOSink? out;
  Object? writeError;
  try {
    final req = await client.getUrl(url).timeout(const Duration(seconds: 20));
    req.headers.set(HttpHeaders.userAgentHeader, 'serene-music');
    req.headers.set(HttpHeaders.acceptHeader, 'application/octet-stream');
    req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    if (have > 0) {
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=$have-');
      // A changed file is sent whole (200) instead of only its end.
      req.headers.set(HttpHeaders.ifRangeHeader, part.validator!);
    }
    final res = await req.close().timeout(const Duration(seconds: 20));
    final etag = res.headers.value(HttpHeaders.etagHeader);
    final validator = etag != null && !etag.startsWith('W/') ? etag : res.headers.value(HttpHeaders.lastModifiedHeader);
    switch (res.statusCode) {
      case 206:
        final m = RegExp(r'^bytes (\d+)-\d+/(\d+|\*)$').firstMatch(res.headers.value(HttpHeaders.contentRangeHeader) ?? '');
        final sameFile = m != null &&
            int.parse(m[1]!) == have &&
            (part.total == null || m[2] == '*' || int.parse(m[2]!) == part.total) &&
            (validator == null || validator == part.validator);
        if (!sameFile) {
          // Some servers ignore If-Range: never join two different files.
          await part.delete();
          throw const _TryAgain(_stalled, 'another file came back');
        }
      case 200:
        have = 0;
        part
          ..validator = validator
          ..total = res.contentLength >= 0 ? res.contentLength : null;
      case 416:
        await part.delete(); // what is here doesn't fit the file there
        throw const _TryAgain(_stalled, '416');
      case 408 || 425 || 429 || >= 500:
        throw _TryAgain('The download failed (${res.statusCode})', '${res.statusCode}');
      default:
        await part.delete();
        throw DownloadFailure(res.statusCode == 404 ? 'The update file was not found' : 'The download failed (${res.statusCode})');
    }
    out = part.file.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
    unawaited(out.done.then<void>((_) {}, onError: (Object e) => writeError = e));
    if (have == 0 && part.validator != null) await part.save();
    cancel.note(null);
    final total = part.total;
    onProgress(have, total);
    final watch = Stopwatch()..start();
    var lastTick = -1000;
    await for (final chunk in res.timeout(idle)) {
      if (cancel.isCancelled) throw const DownloadCancelled();
      if (writeError != null) throw writeError!;
      out.add(chunk);
      have += chunk.length;
      if (watch.elapsedMilliseconds - lastTick >= 80) {
        lastTick = watch.elapsedMilliseconds;
        onProgress(have, total);
      }
    }
    await out.flush();
    if (total != null && have < total) throw const _TryAgain(_stalled, 'ended early');
    onProgress(have, total);
  } on TimeoutException {
    throw const _TryAgain(_stalled, 'nothing came in time');
  } on SocketException catch (e) {
    throw _TryAgain(_offline, 'network ${e.osError?.errorCode ?? ''}'.trim());
  } on HttpException {
    throw const _TryAgain(_offline, 'cut off');
  } on TlsException {
    throw const _TryAgain(_offline, 'secure connection failed');
  } finally {
    try {
      await out?.close();
    } catch (_) {}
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
