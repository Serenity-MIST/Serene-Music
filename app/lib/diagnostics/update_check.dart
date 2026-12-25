/// Asks GitHub whether a newer release exists. Plain `dart:io`, no package.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/desktop/desktop.dart';
import '../core/desktop/desktop_updates.dart' show pickWindowsAsset;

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

/// Where updates come from when the person types nothing.
const defaultUpdateRepo = 'Serenity-MIST/Serene-Music';

/// The repo to ask: the typed one, or the default when the setting is empty.
String effectiveUpdateRepo(String setting) => setting.trim().isEmpty ? defaultUpdateRepo : setting.trim();

/// One file attached to a release.
class ReleaseAsset {
  const ReleaseAsset({required this.name, required this.url, this.size});
  final String name;
  final String url;

  /// Bytes, as GitHub reports it (null if unknown).
  final int? size;

  Map<String, Object?> toJson() => {'name': name, 'url': url, 'size': size};

  static ReleaseAsset? tryFromJson(Object? m) {
    if (m is! Map) return null;
    final n = m['name'], u = m['url'];
    if (n is! String || u is! String) return null;
    final s = m['size'];
    return ReleaseAsset(name: n, url: u, size: s is num ? s.toInt() : null);
  }
}

class UpdateAvailable extends UpdateResult {
  const UpdateAvailable({
    required this.version,
    required this.notes,
    required this.htmlUrl,
    this.apkUrl,
    this.assets = const [],
    this.hashes = const {},
    this.beta = false,
  });
  final String version;

  /// Not finished: only offered with "Beta updates" on.
  final bool beta;
  final String notes;
  final String htmlUrl;
  final String? apkUrl;

  /// Every file on the release.
  final List<ReleaseAsset> assets;

  /// sha256 values the release notes give: file name (or `*` for "all files") to hex.
  final Map<String, String> hashes;

  Map<String, Object?> toJson() => {
    'version': version,
    'notes': notes,
    'html_url': htmlUrl,
    'apk_url': apkUrl,
    'assets': [for (final a in assets) a.toJson()],
    'hashes': hashes,
    'beta': beta,
  };

  static UpdateAvailable? tryFromJson(Object? m) {
    if (m is! Map) return null;
    final v = m['version'], u = m['html_url'];
    if (v is! String || u is! String) return null;
    final a = m['assets'], h = m['hashes'];
    return UpdateAvailable(
      version: v,
      notes: (m['notes'] ?? '') as String,
      htmlUrl: u,
      apkUrl: m['apk_url'] as String?,
      assets: a is List ? [for (final x in a) ?ReleaseAsset.tryFromJson(x)] : const [],
      hashes: h is Map ? {for (final e in h.entries) if (e.key is String && e.value is String) e.key as String: e.value as String} : const {},
      beta: m['beta'] == true,
    );
  }
}

/// Reads sha256 values out of release notes: `sha256: <hex>` (all files) or
/// `<hex>  file.apk` / `sha256: <hex> file.apk` (one file; `.exe` for a PC).
Map<String, String> parseNoteHashes(String body) {
  final out = <String, String>{};
  final tagged = RegExp(r'sha-?256\W{0,6}([0-9a-fA-F]{64})(?:[\s:*]+([^\s`]+\.(?:apk|exe)))?', caseSensitive: false);
  final plain = RegExp(r'^\s*([0-9a-fA-F]{64})\s+\*?([^\s`]+\.(?:apk|exe))\s*$', multiLine: true);
  for (final m in tagged.allMatches(body)) {
    out[m[2] ?? '*'] = m[1]!.toLowerCase();
  }
  for (final m in plain.allMatches(body)) {
    out[m[2]!] = m[1]!.toLowerCase();
  }
  return out;
}

/// Picks the APK for this phone: its own ABI first, then universal, then any APK.
/// [abi] is Android's name (`arm64-v8a`, `armeabi-v7a`, `x86_64`) or null if unknown.
ReleaseAsset? pickApkAsset(List<ReleaseAsset> assets, String? abi) {
  final apks = [for (final a in assets) if (a.name.toLowerCase().endsWith('.apk')) a];
  if (apks.isEmpty) return null;
  ReleaseAsset? has(String tag) => apks.where((a) => a.name.toLowerCase().contains(tag)).firstOrNull;
  final want = switch ((abi ?? '').toLowerCase()) {
    'arm64-v8a' || 'arm64' => 'arm64',
    'armeabi-v7a' || 'armeabi' || 'armv7' => 'armv7',
    'x86_64' => 'x86_64', // emulators on a PC
    _ => null,
  };
  return (want == null ? null : has(want)) ?? has('universal') ?? apks.first;
}

/// Release notes as calm plain text: no markdown symbols, tidy bullets.
String plainReleaseNotes(String md) {
  var s = md.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  s = s.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  s = s.replaceAll(RegExp(r'<[^>\n]+>'), '');
  s = s.replaceAll(RegExp(r'```[^\n]*\n?'), '');
  s = s.replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!);
  final lines = <String>[];
  for (var line in s.split('\n')) {
    line = line.trimRight();
    // The checksum line is for the app, not for people.
    if (RegExp(r'sha-?256', caseSensitive: false).hasMatch(line) && RegExp(r'[0-9a-fA-F]{64}').hasMatch(line)) continue;
    line = line.replaceFirst(RegExp(r'^\s{0,3}#{1,6}\s*'), '');
    line = line.replaceFirst(RegExp(r'^\s*>\s?'), '');
    if (RegExp(r'^\s*([-*_]\s*){3,}$').hasMatch(line)) continue;
    line = line.replaceFirstMapped(RegExp(r'^(\s*)[-*+]\s+'), (m) => '${m[1]}• ');
    line = line.replaceAllMapped(RegExp(r'(\*\*|__)(.+?)\1'), (m) => m[2]!);
    line = line.replaceAllMapped(RegExp(r'(?<![\w*])[*_](?!\s)(.+?)(?<!\s)[*_](?![\w*])'), (m) => m[1]!);
    line = line.replaceAll('`', '').replaceAll('~~', '');
    lines.add(line);
  }
  return lines.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trim();
}

class UpdateError extends UpdateResult {
  const UpdateError(this.message);
  final String message;
}

/// Gets the body of [url] as text; throws on any failure.
typedef ReleaseFetcher = Future<String> Function(Uri url);

final _repoRe = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');

bool isValidRepo(String s) => _repoRe.hasMatch(s);

/// GitHub leaves betas out of `latest`; the list has them.
Uri releasesUri(String repo, {bool beta = false}) =>
    Uri.parse('https://api.github.com/repos/$repo/releases${beta ? '?per_page=30' : '/latest'}');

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

/// The newest release of a GitHub release list, betas included, as one release body.
String newestOfList(String body) {
  final list = jsonDecode(body);
  if (list is! List) throw const FormatException('not a list');
  Map? best;
  SemVer? bestVersion;
  for (final m in list) {
    if (m is! Map || m['draft'] == true) continue;
    final tag = m['tag_name'];
    final v = tag is String ? SemVer.tryParse(tag) : null;
    if (v == null || (bestVersion != null && v.compareTo(bestVersion) <= 0)) continue;
    best = m;
    bestVersion = v;
  }
  if (best == null) throw const HttpException('No releases found for that repo');
  return jsonEncode(best);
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
    final found = <ReleaseAsset>[];
    final raw = m['assets'];
    if (raw is List) {
      for (final a in raw) {
        if (a is! Map) continue;
        final n = a['name'], u = a['browser_download_url'];
        if (n is! String || u is! String) continue;
        final sz = a['size'];
        found.add(ReleaseAsset(name: n, url: u, size: sz is num ? sz.toInt() : null));
      }
    }
    // A release made only for phones is no update for a PC.
    if (isDesktop && pickWindowsAsset(found) == null) return const UpdateUpToDate();
    final notes = ((m['body'] ?? '') as String).trim();
    return UpdateAvailable(
      version: SemVer.tryParse(tag)!.toString(),
      notes: notes,
      htmlUrl: (m['html_url'] ?? '') as String,
      apkUrl: pickApkAsset(found, null)?.url,
      assets: found,
      hashes: parseNoteHashes(notes),
      beta: m['prerelease'] == true || SemVer.tryParse(tag)!.pre.isNotEmpty,
    );
  } catch (_) {
    return const UpdateError('Could not read the answer from GitHub');
  }
}

Future<UpdateResult> checkForUpdates({
  required String repo,
  required String currentVersion,
  ReleaseFetcher fetch = httpFetch,
  bool beta = false,
}) async {
  final r = effectiveUpdateRepo(repo);
  if (!isValidRepo(r)) return const UpdateError('Use the form owner/repo');
  try {
    final body = await fetch(releasesUri(r, beta: beta));
    return parseRelease(beta ? newestOfList(body) : body, currentVersion);
  } on TimeoutException {
    return const UpdateError('GitHub did not answer in time');
  } on HttpException catch (e) {
    return UpdateError(e.message);
  } on FormatException {
    return const UpdateError('Could not read the answer from GitHub');
  } on SocketException {
    return const UpdateError('No connection');
  } catch (e) {
    return UpdateError('$e');
  }
}
