/// Downloads the app's update with Android's own DownloadManager, which keeps
/// going when Serene is hidden or closed and carries on by itself after the
/// signal drops or the phone changes network. When Android can't do it, the
/// Dart downloader (which also carries on from where it was) takes over.
library;

import 'dart:async';
import 'dart:io';

import '../../diagnostics/apk_download.dart';
import 'device_links.dart' show appLog;
import 'native_bridge.dart';

/// The calls to UpdateDownload.kt; faked in tests.
class UpdateDownloadCalls {
  const UpdateDownloadCalls();
  static const _native = SereneNative();

  bool get available => SereneNative.onAndroid;

  /// Joins a running or finished download of [url], or starts one.
  Future<void> start(Uri url, String name) => _native.call<bool>('updateStart', {'url': '$url', 'name': name, 'title': 'Serene update'});

  /// `state`: running, waiting, done, failed, gone. Also url, got, total, reason.
  Future<Map<String, Object?>> status() async => (await _native.call<Map<Object?, Object?>>('updateStatus') ?? const {}).cast<String, Object?>();
  Future<bool> finish(String dest) async => await _native.call<bool>('updateFinish', {'dest': dest}) ?? false;
  Future<void> cancel() => _native.call<void>('updateCancel');
}

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

String waitingNote(Object? reason) => reason == 'wifi' ? 'Waiting for Wi-Fi' : 'Waiting for the network';

/// The [ApkDownloader] the app uses.
class UpdateDownloader {
  UpdateDownloader({
    this.calls = const UpdateDownloadCalls(),
    this.fallback = httpDownload,
    this.every = const Duration(milliseconds: 500),
    this.log = appLog,
  });

  final UpdateDownloadCalls calls;
  final ApkDownloader fallback;
  final Duration every;
  final void Function(String line) log;

  /// Is an earlier download of [url] still there (running or finished)?
  Future<bool> hasOngoing(String url) async {
    if (!calls.available) return false;
    try {
      final s = await calls.status();
      return s['url'] == url && const {'running', 'waiting', 'done'}.contains(s['state']);
    } catch (_) {
      return false;
    }
  }

  Future<void> download(
    Uri url,
    File dest, {
    required void Function(int received, int? total) onProgress,
    required DownloadCancel cancel,
  }) async {
    if (calls.available) {
      try {
        if (await _android(url, dest, onProgress, cancel)) return;
      } on DownloadCancelled {
        await _forget();
        rethrow;
      } on DownloadFailure {
        await _forget();
        rethrow;
      } catch (e) {
        log("[update] Android's downloader is not available: ${e.runtimeType}");
      }
      await _forget();
      if (cancel.isCancelled) throw const DownloadCancelled();
      cancel.note(null);
    }
    await fallback(url, dest, onProgress: onProgress, cancel: cancel);
  }

  Future<void> _forget() async {
    try {
      await calls.cancel();
    } catch (_) {}
  }

  /// True when the file is at [dest]; false when Android gave up on it.
  Future<bool> _android(Uri url, File dest, void Function(int, int?) onProgress, DownloadCancel cancel) async {
    await dest.parent.create(recursive: true);
    if (cancel.isCancelled) throw const DownloadCancelled();
    await calls.start(url, dest.uri.pathSegments.last);
    log("[update] Android's downloader has it");
    var said = '';
    var saidPart = -1;
    while (true) {
      if (cancel.isCancelled) throw const DownloadCancelled();
      final s = await calls.status();
      if (cancel.isCancelled) throw const DownloadCancelled();
      final got = (s['got'] as num?)?.toInt() ?? 0;
      final total = (s['total'] as num?)?.toInt() ?? -1;
      // Where it is, when that changes and every tenth: never twice a second.
      final now = "${s['state']} ${s['reason'] ?? ''}".trim();
      final part = total > 0 ? got * 10 ~/ total : 0;
      if (now != said || part != saidPart) {
        final joined = said.isEmpty && got > 0 ? 'carrying on, ' : '';
        said = now;
        saidPart = part;
        log('[update] $joined$now, ${_mb(got)} of ${total > 0 ? _mb(total) : '?'} MB');
      }
      switch (s['state']) {
        case 'done':
          cancel.note(null);
          onProgress(got, total > 0 ? total : null);
          return calls.finish(dest.path);
        case 'failed':
          if (s['reason'] == 'space') throw const DownloadFailure('There is not enough space for the update');
          log("[update] Android's downloader gave up, trying another way");
          return false;
        case 'gone':
          // Cancelled in the notification.
          throw const DownloadCancelled();
        case 'waiting':
          cancel.note(waitingNote(s['reason']));
          onProgress(got, total > 0 ? total : null);
        default:
          cancel.note(null);
          onProgress(got, total > 0 ? total : null);
      }
      // Frozen with the app while hidden; Android carries on without it.
      await Future<void>.delayed(every);
    }
  }
}
