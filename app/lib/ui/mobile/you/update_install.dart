/// "Download and install": picks the APK for this phone, makes sure Android allows
/// installs from Serene, downloads with progress, checks size and sha256, then hands the
/// file to Android's installer (see `apk_installer.dart` for the native side).
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/desktop/desktop_updates.dart';
import '../../../core/device/device_links.dart' show appLog;
import '../../../core/device/quiet_installer.dart';
import '../../../diagnostics/apk_download.dart';
import '../../../diagnostics/apk_installer.dart';
import '../../../diagnostics/update_check.dart';
import 'update_providers.dart';

sealed class InstallState {
  const InstallState();

  /// Serene is fetching it by itself: no card until it is ready.
  bool get quiet => false;
}

class InstallIdle extends InstallState {
  const InstallIdle();
}

/// Looking at the release and the phone, before anything is downloaded.
class InstallPreparing extends InstallState {
  const InstallPreparing({this.quiet = false});
  @override
  final bool quiet;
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
  const InstallDownloading(this.received, this.total, {this.note, this.quiet = false});
  @override
  final bool quiet;
  final int received;
  final int? total;

  /// Why it stands still, in plain words ("Waiting for the network"), or null.
  final String? note;
  double? get fraction => total == null || total == 0 ? null : (received / total!).clamp(0.0, 1.0);
}

class InstallVerifying extends InstallState {
  const InstallVerifying({this.quiet = false});
  @override
  final bool quiet;
}

/// Downloaded and checked. It goes in on "Restart to update", or by itself when Serene isn't used.
class InstallReady extends InstallState {
  const InstallReady(this.version, this.path);
  final String version;
  final String path;
}

/// The new version is going in; Serene ends any moment.
class InstallRestarting extends InstallState {
  const InstallRestarting();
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
  final base = n.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
  return base.isEmpty ? 'update.apk' : base;
}

/// Completes when the app is on screen: Android doesn't let a hidden app open the
/// installer, so a download that finished meanwhile waits for the person.
Future<void> _onScreen() {
  final WidgetsBinding binding;
  try {
    binding = WidgetsBinding.instance;
  } catch (_) {
    return Future.value(); // no app (a plain test)
  }
  final now = binding.lifecycleState;
  if (now == null || now == AppLifecycleState.resumed) return Future.value();
  final done = Completer<void>();
  late final AppLifecycleListener l;
  l = AppLifecycleListener(onResume: () {
    l.dispose();
    if (!done.isCompleted) done.complete();
  });
  return done.future;
}

class UpdateInstallNotifier extends Notifier<InstallState> {
  DownloadCancel? _cancel;
  int _run = 0;

  /// The version that was already fetched by itself, or tried: once is enough.
  String? _tried;

  QuietInstaller? get _quietly => ref.read(quietInstallerProvider);

  @override
  InstallState build() {
    ref.listen<UpdateResult?>(updateProvider, (_, now) => unawaited(Future.microtask(() => _found(now))), fireImmediately: true);
    // "Not now" also means: not by itself when Serene is closed.
    ref.listen(updateDismissedProvider, (_, _) => unawaited(_setLater()));
    final network = _quietly?.networkChanges.listen((_) => unawaited(_network()));
    ref.onDispose(() => network?.cancel());
    return const InstallIdle();
  }

  Future<void> _found(UpdateResult? now) async {
    if (!ref.mounted) return;
    final st = state;
    if (st is InstallReady && (now is UpdateUpToDate || (now is UpdateAvailable && now.version != st.version))) {
      // Another version, or betas were switched off: the file that is here is not wanted.
      state = const InstallIdle();
      await _guard(() async => _quietly?.never());
    }
    if (now is UpdateAvailable && ref.mounted) await _begin(now);
  }

  Future<void> _setLater() async {
    final st = state;
    if (st is! InstallReady) return;
    await _guard(() async => _wanted(st.version, ref.read(updateDismissedProvider).value) ? _quietly?.later(st.path) : _quietly?.never());
  }

  /// Fetches the update by itself where it can also be installed quietly, and
  /// carries on with a download that was asked for before Serene was closed.
  Future<void> _begin(UpdateAvailable u) async {
    if (state is! InstallIdle) return;
    final q = _quietly;
    final fresh = q != null && _tried != u.version;
    if (fresh) state = const InstallPreparing(quiet: true);
    final me = _run;
    var go = false, quiet = false;
    try {
      if (me == 0 && await _askedBefore(u)) {
        go = true;
      } else if (fresh && await q.can() && await q.freeNetwork()) {
        await ref.read(updateDismissedProvider.future);
        go = quiet = ref.mounted && ref.read(updateOfferProvider) != null;
      }
    } catch (e) {
      appLog('[update] not fetched by itself: ${e.runtimeType}');
    }
    if (!ref.mounted || me != _run) return;
    if (fresh) state = const InstallIdle();
    if (!go) return;
    if (quiet) _tried = u.version;
    await _go(quiet: quiet);
  }

  /// Nobody asked for a quiet download: it stops on mobile data and carries on on Wi-Fi.
  Future<void> _network() async {
    final q = _quietly;
    if (q == null) return;
    await _guard(() async {
      final free = await q.freeNetwork();
      if (!ref.mounted) return;
      final st = state;
      if (!free && st is InstallDownloading && st.quiet) {
        _tried = null;
        _cancel?.cancel(keepPart: true);
      } else if (free && st is InstallIdle) {
        final u = ref.read(updateProvider);
        if (u is UpdateAvailable) await _begin(u);
      }
    });
  }

  Future<void> _guard(Future<void>? Function() f) async {
    try {
      await f();
    } catch (e) {
      appLog('[update] ${e.runtimeType}');
    }
  }

  /// Is a download that was tapped part-way here? (A file beside it says it was.)
  Future<bool> _askedBefore(UpdateAvailable u) async {
    try {
      final dir = await ref.read(updateDirProvider)();
      for (final a in u.assets) {
        final at = '${dir.path}/${_safeName(a.name)}';
        if (await hasPartOf(File(at), a.url) && await File('$at.asked').exists()) return true;
      }
    } catch (_) {
      // No folder to look in: the card's button starts it.
    }
    return false;
  }

  /// The one tap. Also the Retry, and "Restart to update".
  Future<void> start() async {
    final st = state;
    if (st is InstallReady) return _restart(st);
    final busy = st is InstallPreparing || st is InstallDownloading || st is InstallVerifying || st is InstallRestarting;
    if (busy) return;
    await _go();
  }

  Future<void> _restart(InstallReady ready) async {
    state = const InstallRestarting();
    try {
      appLog('[update] installing ${ready.version}');
      await _quietly!.now(ready.path);
      // Serene ends here. Still running a while later: Android asked first, or it failed.
      await Future<void>.delayed(const Duration(seconds: 30));
      if (ref.mounted && state is InstallRestarting) state = ready;
    } catch (e) {
      if (ref.mounted) state = InstallFailed(plainInstallError(e));
    }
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

  Future<void> _go({bool quiet = false}) async {
    var update = ref.read(updateProvider);
    if (update is! UpdateAvailable) return;
    final me = ++_run;
    bool stale() => me != _run;
    state = InstallPreparing(quiet: quiet);
    final installer = ref.read(apkInstallerProvider);
    File? file;
    try {
      // Ask GitHub fresh right before downloading: the card may be out of date.
      final fresh = quiet ? update : await ref.read(updateProvider.notifier).askFresh();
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
      final asset = isDesktop ? pickWindowsAsset(update.assets) : pickApkAsset(update.assets, abi);
      if (asset == null) throw DownloadFailure('This release has no app file for this ${isDesktop ? 'PC' : 'phone'}');
      if (!await installer.canInstall()) {
        if (!stale()) state = const InstallNeedsPermission();
        return;
      }
      if (stale()) return;
      final expectedSha = await _expectedSha(update, asset);
      if (stale()) return;
      // The setup file is not signed, so its checksum is the only proof it is ours.
      if (isDesktop && expectedSha == null) throw const DownloadFailure('This update has no checksum, so Serene will not install it');

      final dir = await ref.read(updateDirProvider)();
      await dir.create(recursive: true);
      file = File('${dir.path}/${_safeName(asset.name)}');
      // The whole file is here already (the installer was closed): no new download.
      if (!await _alreadyHere(file, asset, expectedSha)) {
        if (await file.exists()) await file.delete();
        await _tidyOlder(dir);
        if (!quiet) await File('${file.path}.asked').writeAsString('');

        String? note;
        var got = 0;
        int? total = asset.size;
        void show() => state = InstallDownloading(got, total, note: note, quiet: quiet);
        late final DownloadCancel cancel;
        cancel = _cancel = DownloadCancel(onNote: (n) {
          note = n;
          if (!stale() && !cancel.isCancelled) show();
        });
        show();
        await ref.read(quiet ? quietDownloaderProvider : apkDownloaderProvider)(
          Uri.parse(asset.url),
          file,
          cancel: cancel,
          onProgress: (g, t) {
            if (stale() || cancel.isCancelled) return;
            got = g;
            total = t ?? asset.size;
            show();
          },
        );
        await _forgetAsked(file);
        if (stale()) return;
        state = InstallVerifying(quiet: quiet);
        await verifyDownload(file, expectedSize: asset.size, expectedSha256: expectedSha);
      }
      if (stale()) return;
      await _forgetAsked(file);
      final q = _quietly;
      if (q != null && await q.can()) {
        if (stale()) return;
        state = InstallReady(update.version, file.path);
        appLog('[update] ${update.version} is ready');
        await _setLater();
        return;
      }
      await _onScreen();
      if (stale()) return;
      await installer.install(file.path);
      if (!stale()) state = const InstallHandedOff();
    } on DownloadCancelled {
      await _tidy(file);
      if (!quiet) await _forgetAsked(file);
      // Not cancelled here (the network changed): back to the first card.
      if (!stale()) state = const InstallIdle();
    } catch (e) {
      await _tidy(file);
      if (!stale()) state = quiet ? const InstallIdle() : InstallFailed(plainInstallError(e));
    }
  }

  Future<void> _forgetAsked(File? f) async {
    try {
      if (f != null && await File('${f.path}.asked').exists()) await File('${f.path}.asked').delete();
    } catch (_) {}
  }

  /// Whole files of older updates; parts are tidied by the downloader.
  Future<void> _tidyOlder(Directory dir) async {
    try {
      await for (final f in dir.list()) {
        if (f is File && (f.path.endsWith('.apk') || f.path.endsWith('.exe'))) await f.delete();
      }
    } catch (_) {}
  }

  /// Only trusted when its checksum is known and right.
  Future<bool> _alreadyHere(File f, ReleaseAsset asset, String? sha) async {
    if (sha == null || sha.isEmpty || !await f.exists()) return false;
    try {
      await verifyDownload(f, expectedSize: asset.size, expectedSha256: sha);
      return true;
    } catch (_) {
      return false;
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

/// The update the cards show: none while Serene fetches it by itself.
final updateCardProvider = Provider<UpdateAvailable?>((ref) => ref.watch(updateInstallProvider).quiet ? null : ref.watch(updateOfferProvider));

/// An update that only needs a restart, and wasn't put off with "Not now".
/// A check that fails later doesn't take it away.
final updateReadyProvider = Provider<bool>((ref) {
  final st = ref.watch(updateInstallProvider);
  return st is InstallReady && _wanted(st.version, ref.watch(updateDismissedProvider).value);
});

/// Not put off with "Not now".
bool _wanted(String version, String? dismissed) => dismissed == null || dismissed.isEmpty || isNewerVersion(version, dismissed);
