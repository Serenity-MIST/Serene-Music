/// "Download and install": picks the APK for this phone, makes sure Android allows
/// installs from Serene, downloads with progress, checks size and sha256, then hands the
/// file to Android's installer (see `apk_installer.dart` for the native side).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../diagnostics/apk_download.dart';
import '../../../diagnostics/apk_installer.dart';
import '../../../diagnostics/update_check.dart';
import 'update_providers.dart';

sealed class InstallState {
  const InstallState();
}

class InstallIdle extends InstallState {
  const InstallIdle();
}

/// Looking at the release and the phone, before anything is downloaded.
class InstallPreparing extends InstallState {
  const InstallPreparing();
}

/// Installs from Serene are switched off in Android: the card shows the dialog.
class InstallNeedsPermission extends InstallState {
  const InstallNeedsPermission();
}

/// The person is in Android settings; continue when they come back.
class InstallWaitingForSwitch extends InstallState {
  const InstallWaitingForSwitch();
}

class InstallDownloading extends InstallState {
  const InstallDownloading(this.received, this.total);
  final int received;
  final int? total;
  double? get fraction => total == null || total == 0 ? null : (received / total!).clamp(0.0, 1.0);
}

class InstallVerifying extends InstallState {
  const InstallVerifying();
}

/// Android's installer is open; the person finishes there.
class InstallHandedOff extends InstallState {
  const InstallHandedOff();
}

class InstallFailed extends InstallState {
  const InstallFailed(this.message);
  final String message;
}

/// One plain line for any error.
String plainInstallError(Object e) {
  if (e is DownloadFailure) return e.message;
  if (e is SocketException || e is TimeoutException || e is HttpException) return 'No connection. Check your internet and try again';
  var s = '$e';
  for (final p in ['Bad state: ', 'Exception: ', 'StateError: ']) {
    if (s.startsWith(p)) s = s.substring(p.length);
  }
  s = s.trim();
  return s.isEmpty ? 'The update did not work. Try again' : s;
}

/// A file name that is safe to create in the update folder.
String _safeName(String n) {
  final base = n.split(RegExp(r'[\/]')).last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return base.isEmpty ? 'update.apk' : base;
}

class UpdateInstallNotifier extends Notifier<InstallState> {
  DownloadCancel? _cancel;
  int _run = 0;

  @override
  InstallState build() => const InstallIdle();

  /// The one tap. Also the Retry.
  Future<void> start() async {
    final busy = state is InstallPreparing || state is InstallDownloading || state is InstallVerifying;
    if (busy) return;
    await _go();
  }

  /// Stops a download (or any wait) and goes back to the first card.
  void cancel() {
    _run++;
    _cancel?.cancel();
    state = const InstallIdle();
  }

  /// The dialog's button: opens Android's switch and waits for the person to come back.
  Future<void> openSettings() async {
    try {
      await ref.read(apkInstallerProvider).openInstallSettings();
      state = const InstallWaitingForSwitch();
    } catch (e) {
      state = InstallFailed(plainInstallError(e));
    }
  }

  /// The app came back to the front: carry on if the switch is on now.
  Future<void> resumed() async {
    if (state is! InstallWaitingForSwitch) return;
    await _go();
  }

  Future<void> _go() async {
    var update = ref.read(updateProvider);
    if (update is! UpdateAvailable) return;
    final me = ++_run;
    bool stale() => me != _run;
    state = const InstallPreparing();
    final installer = ref.read(apkInstallerProvider);
    File? file;
    try {
      // Ask GitHub fresh right before downloading: the card may be out of date.
      final fresh = await ref.read(updateProvider.notifier).askFresh();
      if (stale()) return;
      if (fresh is UpdateUpToDate) {
        // Already on the newest: stop calmly (the card goes away).
        await ref.read(updateProvider.notifier).adopt(fresh);
        if (!stale()) state = const InstallIdle();
        return;
      }
      if (fresh is UpdateAvailable && fresh.version != update.version) {
        // A newer release came out: show it on the card and fetch that one.
        await ref.read(updateProvider.notifier).adopt(fresh);
        if (stale()) return;
        update = fresh;
      }
      // No connection (or any other trouble asking): carry on with the card's release.
      String? abi;
      try {
        abi = await installer.deviceAbi();
      } catch (_) {}
      final asset = pickApkAsset(update.assets, abi);
      if (asset == null) throw const DownloadFailure('This release has no app file for this phone');
      if (!await installer.canInstall()) {
        if (!stale()) state = const InstallNeedsPermission();
        return;
      }
      if (stale()) return;
      final expectedSha = await _expectedSha(update, asset);
      if (stale()) return;

      final dir = await ref.read(updateDirProvider)();
      await dir.create(recursive: true);
      file = File('${dir.path}/${_safeName(asset.name)}');
      if (await file.exists()) await file.delete();

      final cancel = _cancel = DownloadCancel();
      state = InstallDownloading(0, asset.size);
      await ref.read(apkDownloaderProvider)(
        Uri.parse(asset.url),
        file,
        cancel: cancel,
        onProgress: (got, total) {
          if (stale() || cancel.isCancelled) return;
          state = InstallDownloading(got, total ?? asset.size);
        },
      );
      if (stale()) return;
      state = const InstallVerifying();
      await verifyDownload(file, expectedSize: asset.size, expectedSha256: expectedSha);
      if (stale()) return;
      await installer.install(file.path);
      if (!stale()) state = const InstallHandedOff();
    } on DownloadCancelled {
      await _tidy(file);
    } catch (e) {
      await _tidy(file);
      if (!stale()) state = InstallFailed(plainInstallError(e));
    }
  }

  Future<void> _tidy(File? f) async {
    try {
      if (f != null && await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// The checksum for [asset]: a `<file>.sha256` asset, else a line in the release notes.
  Future<String?> _expectedSha(UpdateAvailable u, ReleaseAsset asset) async {
    final side = u.assets.where((a) => a.name.toLowerCase() == '${asset.name.toLowerCase()}.sha256').firstOrNull;
    if (side != null) {
      try {
        final text = await ref.read(releaseFetcherProvider)(Uri.parse(side.url));
        final m = RegExp(r'\b([0-9a-fA-F]{64})\b').firstMatch(text);
        if (m != null) return m[1]!.toLowerCase();
      } catch (_) {}
      throw const DownloadFailure("Couldn't read the file's checksum. Try again");
    }
    return u.hashes[asset.name] ?? u.hashes['*'];
  }
}

final updateInstallProvider = NotifierProvider<UpdateInstallNotifier, InstallState>(UpdateInstallNotifier.new);
