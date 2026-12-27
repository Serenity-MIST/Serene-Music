// Cover pictures with a long-lived disk cache.
//
// Use `sereneCoverImage(url)` wherever a cover is drawn. The first load
// downloads into the persistent cache ('sereneCovers', kept 365 days, up to
// 2000 pictures); after that covers come from disk and work offline.
import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

import '../../diagnostics/app_log.dart' show AppLog;
import '../../diagnostics/slow_watch.dart';
import '../player/log_safe.dart';

/// Cache settings for covers (the defaults, 30 days / 200 files, evict too soon).
const String coverCacheKey = 'sereneCovers';
const Duration coverCacheLifetime = Duration(days: 365);
const int coverCacheMaxObjects = 2000;

CacheManager? _manager;

var _loads = 0, _loadBytes = 0, _loadBiggest = 0;

/// Picture files read since the last look: how many, their bytes together, the biggest.
(int, int, int) coverLoads() {
  final r = (_loads, _loadBytes, _loadBiggest);
  _loads = _loadBytes = _loadBiggest = 0;
  return r;
}

/// Covers whose failure is in the log already.
final _failed = <String>{};

void _logFailed(String cover, String where, Object e) {
  if (_failed.length < 200 && _failed.add(cover)) AppLog.line('cover', 'not loaded on ${ScreenNow.name} from $where: ${logReason(e)}');
}

/// Waits before trying a picture again. A page can stay open for hours, and
/// nothing else would ask for its missing pictures again.
@visibleForTesting
List<Duration> coverRetries = const [Duration(seconds: 2), Duration(seconds: 10), Duration(seconds: 40)];

/// [load], and again after each of [coverRetries] while it is [worth] it.
Future<T> _again<T>(Future<T> Function() load, bool Function(Object e) worth, void Function(Object e) failed) async {
  for (var i = 0; ; i++) {
    try {
      return await load();
    } catch (e) {
      failed(e);
      if (i >= coverRetries.length || !worth(e)) rethrow;
      await Future<void>.delayed(coverRetries[i]);
    }
  }
}

final _noAddress = <String>{}, _noAddressSaid = <String>{};

/// A song, album or artist is drawn that has no picture address at all.
void noteNoCover(String id) {
  if (_noAddressSaid.length < 2000 && !_noAddressSaid.contains(id)) _noAddress.add(id);
}

/// Says which those were since the last look (use_log.dart asks each second).
void logNoCovers() {
  if (_noAddress.isEmpty) return;
  final n = _noAddress.length;
  AppLog.line('cover', '$n on ${ScreenNow.name} ${n == 1 ? 'has' : 'have'} no picture address: ${_noAddress.take(8).join(', ')}${n > 8 ? ', ...' : ''}');
  _noAddressSaid.addAll(_noAddress);
  _noAddress.clear();
}

/// The shared cover cache. Replaceable in tests.
CacheManager get coverCacheManager => _manager ??= CacheManager(
  Config(
    coverCacheKey,
    stalePeriod: coverCacheLifetime,
    maxNrOfCacheObjects: coverCacheMaxObjects,
  ),
);

@visibleForTesting
set coverCacheManager(CacheManager? m) => _manager = m;

/// Small map so the same URL always gives the same provider instance (Flutter's
/// image cache then keeps the decoded picture between screens).
final LinkedHashMap<String, ImageProvider> _providers = LinkedHashMap();
const int _maxProviders = 600;

/// A path on this device; Windows writes `C:\Users\...`.
bool _isLocal(String url) =>
    url.startsWith('/') ||
    url.startsWith('file:') ||
    RegExp(r'^[A-Za-z]:[\\/]').hasMatch(url);

/// The cover for [url]: a network picture read from the disk cache first, or a
/// file picture for local paths and `file://` URLs. Cheap and synchronous to
/// call; equal URLs give the same instance.
ImageProvider sereneCoverImage(String url) {
  final hit = _providers.remove(url);
  if (hit != null) {
    _providers[url] = hit; // most recently used last
    return hit;
  }
  final ImageProvider p = _isLocal(url)
      ? _FileCover(url.startsWith('file:') ? Uri.parse(url).toFilePath() : url)
      : _CachedCover(url);
  _providers[url] = p;
  if (_providers.length > _maxProviders) {
    _providers.remove(_providers.keys.first);
  }
  return p;
}

/// Like [sereneCoverImage] but null for a null or empty URL.
ImageProvider? sereneCoverImageOrNull(String? url) {
  if (url == null || url.trim().isEmpty) return null;
  return sereneCoverImage(url.trim());
}

/// Download covers into the disk cache without decoding them (for downloaded
/// songs, mixes). Skips local paths and ones already cached; errors are ignored.
Future<void> precacheCovers(Iterable<String> urls) async {
  final todo = urls
      .map((u) => u.trim())
      .where((u) => u.isNotEmpty && !_isLocal(u))
      .toSet()
      .toList();
  const parallel = 4;
  var next = 0;
  Future<void> worker() async {
    while (next < todo.length) {
      final url = todo[next++];
      try {
        final m = coverCacheManager;
        if (await m.getFileFromCache(url) == null) {
          await m.getSingleFile(url).timeout(const Duration(seconds: 20));
        }
      } catch (_) {
        // A cover that won't download is simply not warmed.
      }
    }
  }

  await Future.wait(List.generate(parallel, (_) => worker()));
}

/// A network cover that reads the disk cache first. Equal by URL.
class _CachedCover extends ImageProvider<_CachedCover> {
  const _CachedCover(this.url);
  final String url;

  @override
  Future<_CachedCover> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_CachedCover>(this);

  @override
  ImageStreamCompleter loadImage(
    _CachedCover key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _load(key, decode),
      scale: 1.0,
      debugLabel: url,
    );
  }

  Future<ui.Codec> _load(_CachedCover key, ImageDecoderCallback decode) async {
    final done = SlowWatch.instance.picture();
    try {
      // A picture that isn't there (404) won't be there in a moment either.
      return await _again(() => _fetch(key, decode), (e) => e is IOException && !(e is HttpExceptionWithStatus && e.statusCode < 500 && e.statusCode != 429), (e) {
        done(); // waiting to try again is not slowness
        _logFailed(key.url, urlHost(key.url), e);
      });
    } catch (_) {
      // Flutter keeps a failed picture under its key: let go of it, so the
      // next screen that shows the cover tries again.
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    } finally {
      done();
    }
  }

  Future<ui.Codec> _fetch(_CachedCover key, ImageDecoderCallback decode) async {
    final m = coverCacheManager;
    // Disk first (even when stale, so it works offline), network only if missing.
    var file = await m.getFileFromCache(key.url).then((i) => i?.file);
    file ??= await m.getSingleFile(key.url);
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty) {
      await m.removeFile(key.url);
      throw StateError('Empty cover: ${key.url}');
    }
    _loads++;
    _loadBytes += bytes.length;
    if (bytes.length > _loadBiggest) _loadBiggest = bytes.length;
    try {
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (_) {
      // Not a picture (an error page, a broken download): fetch it afresh next
      // time instead of keeping it for a year.
      await m.removeFile(key.url);
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is _CachedCover && other.url == url;

  @override
  int get hashCode => url.hashCode;

  @override
  String toString() => 'SereneCover($url)';
}

/// A cover kept as a file on this device. One that isn't there yet may be on
/// its way (a playlist's own cover comes with sync).
class _FileCover extends ImageProvider<_FileCover> {
  const _FileCover(this.path);
  final String path;

  @override
  Future<_FileCover> obtainKey(ImageConfiguration configuration) => SynchronousFuture<_FileCover>(this);

  @override
  ImageStreamCompleter loadImage(_FileCover key, ImageDecoderCallback decode) =>
      MultiFrameImageStreamCompleter(codec: _load(key, decode), scale: 1.0, debugLabel: path);

  Future<ui.Codec> _load(_FileCover key, ImageDecoderCallback decode) async {
    try {
      final bytes = await _again(() => File(path).readAsBytes(), (e) => e is FileSystemException, (e) => _logFailed(path, 'a file on this device', e));
      return await decode(await ui.ImmutableBuffer.fromUint8List(bytes));
    } catch (e) {
      _logFailed(path, 'a file on this device', e);
      scheduleMicrotask(() => PaintingBinding.instance.imageCache.evict(key));
      rethrow;
    }
  }

  @override
  bool operator ==(Object other) => other is _FileCover && other.path == path;

  @override
  int get hashCode => path.hashCode;

  @override
  String toString() => 'SereneFileCover($path)';
}
