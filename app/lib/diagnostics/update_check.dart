/// Asks GitHub whether a newer release exists. Plain `dart:io`, no package.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

sealed class UpdateResult {
  const UpdateResult();
}

/// A check is running (only used by the UI).
class UpdateChecking extends UpdateResult {
  const UpdateChecking();
}

class UpdateNotSetUp extends UpdateResult {
  const UpdateNotSetUp();
}

class UpdateUpToDate extends UpdateResult {
  const UpdateUpToDate();
}

class UpdateAvailable extends UpdateResult {
  const UpdateAvailable({
    required this.version,
    required this.notes,
    required this.htmlUrl,
    this.apkUrl,
  });
  final String version;
  final String notes;
  final String htmlUrl;
  final String? apkUrl;

  Map<String, Object?> toJson() => {'version': version, 'notes': notes, 'html_url': htmlUrl, 'apk_url': apkUrl};

  static UpdateAvailable? tryFromJson(Object? m) {
    if (m is! Map) return null;
    final v = m['version'], u = m['html_url'];
    if (v is! String || u is! String) return null;
    return UpdateAvailable(version: v, notes: (m['notes'] ?? '') as String, htmlUrl: u, apkUrl: m['apk_url'] as String?);
  }
}

class UpdateError extends UpdateResult {
  const UpdateError(this.message);
  final String message;
}

/// Gets the body of [url] as text; throws on any failure.
typedef ReleaseFetcher = Future<String> Function(Uri url);

final _repoRe = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');

bool isValidRepo(String s) => _repoRe.hasMatch(s);

Uri releasesUri(String repo) => Uri.parse('https://api.github.com/repos/$repo/releases/latest');

/// Real fetcher: HTTPS GET with a time limit.
Future<String> httpFetch(Uri url) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(url).timeout(const Duration(seconds: 10));
    req.headers.set(HttpHeaders.acceptHeader, 'application/vnd.github+json');
    req.headers.set(HttpHeaders.userAgentHeader, 'serene-music');
    final res = await req.close().timeout(const Duration(seconds: 15));
    final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 15));
    if (res.statusCode == 404) throw const HttpException('No releases found for that repo');
    if (res.statusCode != 200) throw HttpException('GitHub answered ${res.statusCode}');
    return body;
  } finally {
    client.close(force: true);
  }
}

/// Parsed version: numbers plus an optional pre-release tag.
class SemVer implements Comparable<SemVer> {
  const SemVer(this.major, this.minor, this.patch, [this.pre = '']);
  final int major, minor, patch;
  final String pre;

  /// Accepts `v0.2.0`, `0.2`, `1.0.0-beta.1+5`. Null if it isn't a version.
  static SemVer? tryParse(String raw) {
    final m = RegExp(r'^\s*[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:-([0-9A-Za-z.-]+))?(?:\+[0-9A-Za-z.-]+)?\s*$').firstMatch(raw);
    if (m == null) return null;
    return SemVer(int.parse(m[1]!), int.parse(m[2] ?? '0'), int.parse(m[3] ?? '0'), m[4] ?? '');
  }

  @override
  int compareTo(SemVer o) {
    for (final c in [major.compareTo(o.major), minor.compareTo(o.minor), patch.compareTo(o.patch)]) {
      if (c != 0) return c;
    }
    if (pre == o.pre) return 0;
    if (pre.isEmpty) return 1; // a release beats its pre-release
    if (o.pre.isEmpty) return -1;
    final a = pre.split('.'), b = o.pre.split('.');
    for (var i = 0; i < a.length && i < b.length; i++) {
      final x = int.tryParse(a[i]), y = int.tryParse(b[i]);
      final c = (x != null && y != null) ? x.compareTo(y) : (x != null ? -1 : y != null ? 1 : a[i].compareTo(b[i]));
      if (c != 0) return c;
    }
    return a.length.compareTo(b.length);
  }

  @override
  String toString() => '$major.$minor.$patch${pre.isEmpty ? '' : '-$pre'}';
}

/// True if [latest] is newer than [current]. Unparseable versions are not newer.
bool isNewerVersion(String latest, String current) {
  final l = SemVer.tryParse(latest), c = SemVer.tryParse(current);
  if (l == null || c == null) return false;
  return l.compareTo(c) > 0;
}

/// Reads a GitHub "latest release" body. Returns up to date, available or error.
UpdateResult parseRelease(String body, String currentVersion) {
  try {
    final m = jsonDecode(body);
    if (m is! Map) return const UpdateError('Unexpected answer from GitHub');
    final tag = m['tag_name'];
    if (tag is! String || SemVer.tryParse(tag) == null) {
      return const UpdateError('The latest release has no version number');
    }
    if (!isNewerVersion(tag, currentVersion)) return const UpdateUpToDate();
    String? apk;
    final assets = m['assets'];
    if (assets is List) {
      for (final a in assets) {
        if (a is Map && (a['name'] as String? ?? '').toLowerCase().endsWith('.apk')) {
          apk = a['browser_download_url'] as String?;
          break;
        }
      }
    }
    return UpdateAvailable(
      version: SemVer.tryParse(tag)!.toString(),
      notes: ((m['body'] ?? '') as String).trim(),
      htmlUrl: (m['html_url'] ?? '') as String,
      apkUrl: apk,
    );
  } catch (_) {
    return const UpdateError('Could not read the answer from GitHub');
  }
}

Future<UpdateResult> checkForUpdates({
  required String repo,
  required String currentVersion,
  ReleaseFetcher fetch = httpFetch,
}) async {
  final r = repo.trim();
  if (r.isEmpty) return const UpdateNotSetUp();
  if (!isValidRepo(r)) return const UpdateError('Use the form owner/repo');
  try {
    return parseRelease(await fetch(releasesUri(r)), currentVersion);
  } on TimeoutException {
    return const UpdateError('GitHub did not answer in time');
  } on HttpException catch (e) {
    return UpdateError(e.message);
  } on SocketException {
    return const UpdateError('No connection');
  } catch (e) {
    return UpdateError('$e');
  }
}
