/// Downloads the app's update inside Serene, straight away. Android's own
/// DownloadManager did this before, but it could leave a download at 0 MB for
/// minutes on working Wi-Fi. While Serene is hidden a foreground service
/// (UpdateDownloadService.kt) keeps the network open; if Android closes Serene,
/// the next start carries on from the part that is already here.
library;

import 'dart:async';
import 'dart:io';

import '../../diagnostics/apk_download.dart';
import 'device_links.dart' show appLog;
import 'native_bridge.dart';

/// The calls to UpdateDownloadService.kt; faked in tests.
class UpdateDownloadCalls {
  const UpdateDownloadCalls();
  static const _native = SereneNative();

  bool get available => SereneNative.onAndroid;

  /// Shows the notification that keeps the download going. False when Android refused.
  Future<bool> show(int percent) async => await _native.call<bool>('updateShow', {'percent': percent}) ?? false;
  Future<void> stop() => _native.call<void>('updateStop');
}

String _mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

/// The [ApkDownloader] the app uses.
class UpdateDownloader {
  UpdateDownloader({this.calls = const UpdateDownloadCalls(), ApkDownloader? fetch, this.log = appLog}) {
    this.fetch = fetch ??
        (url, dest, {required onProgress, required cancel}) =>
            httpDownload(url, dest, onProgress: onProgress, cancel: cancel, log: (l) => log('[update] $l'));
  }

  /// Null: nothing keeps it going while Serene is hidden.
  final UpdateDownloadCalls? calls;
  late final ApkDownloader fetch;
  final void Function(String line) log;

  Future<void> download(
    Uri url,
    File dest, {
    required void Function(int received, int? total) onProgress,
    required DownloadCancel cancel,
  }) async {
    final watch = Stopwatch()..start();
    var shown = -1;
    var tenth = -1;
    var refused = false;
    Future<void> native = Future.value();

    // One call after another, so a late "show" can never come after the "stop".
    void show(int percent) {
      if (calls?.available != true || percent == shown) return;
      shown = percent;
      native = native.then((_) async {
        try {
          final ok = await calls!.show(percent);
          if (!ok && !refused) log('[update] Android refused to keep it going while hidden');
          refused = !ok;
        } catch (e) {
          if (!refused) log('[update] not kept going while hidden: ${e.runtimeType}');
          refused = true;
        }
      });
    }

    log('[update] download started');
    show(0);
    cancel.note('Connecting...');
    try {
      await fetch(url, dest, cancel: cancel, onProgress: (got, total) {
        if (total != null && total > 0) {
          show(got * 100 ~/ total);
          final t = got * 10 ~/ total;
          if (t != tenth) {
            log('[update] ${tenth < 0 && got > 0 ? 'carrying on, ' : ''}${_mb(got)} of ${_mb(total)} MB after ${watch.elapsed.inSeconds} s');
            tenth = t;
          }
        }
        onProgress(got, total);
      });
    } on DownloadCancelled {
      log('[update] cancelled');
      rethrow;
    } catch (e) {
      log('[update] stopped: ${e is DownloadFailure ? e.message : e.runtimeType}');
      rethrow;
    } finally {
      await native;
      if (calls?.available == true) {
        try {
          await calls!.stop();
        } catch (_) {}
      }
    }
  }
}
