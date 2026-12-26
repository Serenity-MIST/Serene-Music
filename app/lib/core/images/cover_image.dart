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

bool _isLocal(String url) =>
    url.startsWith('/') ||
    url.startsWith('file:') ||
    RegExp(r'^[A-Za-z]:[\/]').hasMatch(url);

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
      ? FileImage(
          File(url.startsWith('file:') ? Uri.parse(url).toFilePath() : url),
        )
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
      return await _fetch(key, decode);
    } catch (e) {
      // Once for each cover: offline a whole page fails at once.
      if (_failed.length < 200 && _failed.add(key.url)) AppLog.line('cover', 'not loaded: ${logReason(e)}');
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
