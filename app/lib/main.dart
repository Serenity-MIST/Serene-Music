import 'diagnostics/device_events.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'core/car/car_services.dart';
import 'core/alarm/alarm.dart';
import 'core/boot/boot_timing.dart';
import 'core/boot/deferred.dart';
import 'core/bridge/bridge.dart';
import 'core/desktop/desktop.dart';
import 'core/desktop/desktop_window.dart';
import 'core/desktop/pc_certificates.dart';
import 'core/desktop/pc_app_icon.dart';
import 'core/themes/theme_now.dart';
import 'design/theme/effects.dart';
import 'core/device/device_links.dart';
import 'core/device/screen_up.dart';
import 'core/device/sign_in_link_messenger.dart';
import 'core/player/bootstrap.dart';
import 'core/player/player_providers.dart';
import 'core/start_core.dart';
import 'core/state/bundled_plugins.dart';
import 'core/state/folder_check.dart';
import 'core/state/startup.dart';
import 'design/design.dart';
import 'design/desktop/pc_theme.dart';
import 'diagnostics/app_log.dart';
import 'diagnostics/app_version.dart';
import 'diagnostics/crash_log.dart';
import 'diagnostics/slow_watch.dart';
import 'diagnostics/use_log.dart';
import 'ui/desktop/pc_send_log.dart';
import 'ui/desktop/pc_shell.dart';
import 'ui/mobile/browse/providers.dart' show homeMixesProvider, recentProvider;
import 'ui/mobile/shell/shell.dart';
import 'ui/mobile/you/alarm_settings.dart' show alarmProvider;
import 'ui/mobile/you/source_updates.dart';
import 'ui/mobile/you/sync_page.dart' show refreshSync;
import 'ui/mobile/you/update_providers.dart';

/// Starts the on-device crash log and hooks every place an error can escape.
/// Nothing is sent anywhere.
Future<void> _installCrashHandlers() async {
  try {
    final dir = await getApplicationSupportDirectory();
    CrashLog.instance = CrashLog(Directory('${dir.path}/crash-log'));
  } catch (e) {
    debugPrint('crash log could not start: $e');
  }
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    reportCrash(details.exception, details.stack);
    if (kDebugMode) (previous ?? FlutterError.presentError)(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    reportCrash(error, stack);
    return true;
  };
}

Future<void> main(List<String> args) async {
  // The Start menu's "Send Serene log": nothing that could be broken is started.
  if (args.contains(sendLogArgument)) {
    WidgetsFlutterBinding.ensureInitialized();
    await trustWebCertificates();
    return runApp(const PcSendLogApp());
  }
  // First thing: starts the boot stopwatch.
  bootTiming.mark(BootStep.main);
  DesktopWindow.hidden = args.contains(hiddenArgument);
  await runZonedGuarded(_main, reportCrash, zoneSpecification: appLogZoneSpec);
}

Future<void> _main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (isDesktop) await DesktopWindow.prepare();
  await AppLog.start();
  if (isDesktop) await trustWebCertificates();
  unawaited(loadAppVersion().then((v) => AppLog.line('app', 'version $v')));
  unawaited(logPhoneAndExitReasons());
  watchNetwork();
  watchMemory();
  StandstillWatch().start();
  attachBootFileLog();
  onScreenUp(() => bootTiming.mark(BootStep.onScreen));
  unawaited(logScreenAndProcessor());
  await _installCrashHandlers();
  await ThemeNow.instance.begin();
  // The launch bloom shows at once; the core starts underneath it.
  runApp(EffectStage(child: SereneBoot(
    boot: _boot,
    errorBuilder: (e, s) {
      reportCrash(e, s);
      return SereneApp(greeting: 'Serene failed to start: $e');
    },
  )));
}

/// Completes after the first frame that has the real app on screen.
final Completer<void> _appFirstFrame = Completer<void>();
bool _firstFrameHooked = false;

Future<Widget> _boot() async {
  String greeting;
  try {
    await initRustCore();
    bootTiming.mark(BootStep.rustLibLoaded);
    ThemeNow.instance.coreUp();
    greeting = coreGreeting();
  } catch (e, s) {
    reportCrash(e, s);
    if (isDesktop) DesktopWindow.showNow();
    return SereneApp(greeting: 'Rust core failed to load: $e');
  }

  try {
    // libmpv and the audio session start while the core opens its database;
    // the player itself waits for the core inside startPlayerCore.
    final core = startSereneCore();
    final player = await startPlayerCore(coreReady: core);
    bootTiming.mark(BootStep.playerReady);
    final container = ProviderContainer(
      observers: [FailedPages()],
      overrides: [serenePlayerProvider.overrideWithValue(player), ...coreHookOverrides(player)],
    );
    if (isDesktop) await _loadPcTheme();
    if (isDesktop) await DesktopWindow.start(player);
    if (Platform.isWindows) unawaited(PcAppIcon.begin());
    // Once the app is up (not before it can show).
    unawaited(Future<void>(() => _afterBoot(container)));
    return UncontrolledProviderScope(
      container: container,
      child: const SereneMusicApp(),
    );
  } catch (e, s) {
    reportCrash(e, s);
    if (isDesktop) DesktopWindow.showNow();
    return SereneApp(greeting: '$greeting\nPlayer failed to start: $e');
  }
}

/// The colour chosen in Settings, before the first page shows.
Future<void> _loadPcTheme() => Future.wait([
  for (final key in PcLook.keys)
    () async {
      try {
        final raw = await getDeviceSetting(key: key);
        if (raw != null) PcLook.take(key, jsonDecode(raw));
      } catch (_) {/* the first choice is fine */}
    }(),
]);

Future<void> _afterBoot(ProviderContainer container) async {
  try {
    // Listen for sign-in links first: a link must not be lost while
    // start-up runs (the core is already up; the result waits for the message).
    startSignInLinkListener();
    // Never wait forever for a frame that may not come.
    final firstFrame = _appFirstFrame.future.timeout(
      const Duration(seconds: 15),
      onTimeout: () {},
    );
    unawaited(_markHomeData(container, firstFrame));
    await Future.wait([
      // The alarm check runs at once; restoring the saved song waits for the
      // first frame.
      runStartup(container, firstFrame: firstFrame).catchError(
        (Object e, StackTrace s) => reportCrash(e, s),
      ),
      runDeferred(
        trigger: firstFrame,
        onStarted: () => bootTiming.mark(BootStep.deferredStarted),
        onDone: () => bootTiming.mark(BootStep.deferredDone),
        // Free song-info plugins that ship in the app: installed on the first
        // start so search works at once; a no-op afterwards. No audio source
        // ships; people add their own.
        soon: [
          () => installBundledPlugins()
              .timeout(
                const Duration(seconds: 20),
                onTimeout: () => debugPrint('bundled plugins: timed out'),
              )
              .catchError(
                (Object e) => debugPrint('bundled plugins failed: $e'),
              ),
        ],
        // About 1.5 s after the first frame, all at the same time.
        later: [
          if (!isDesktop)
            () => askScreen(
              'notification permission',
              container.read(sereneAlarmProvider).requestNotificationPermission,
            ),
          logSettings,
          () => startConditions(container),
          () => _watchAlarm(container),
          () => watchSourceUpdates(container),
          () => _watchUpdates(container),
          checkMusicFolders,
        ],
      ),
    ]);
  } catch (e, s) {
    reportCrash(e, s);
  }
}

/// Looks for an update now, and on a return to the app after half a day.
Future<void> _watchUpdates(ProviderContainer container) async {
  var last = DateTime.now();
  AppLifecycleListener(onResume: () {
    final now = DateTime.now();
    if (now.difference(last) < const Duration(hours: 12)) return;
    last = now;
    unawaited(container.read(updateProvider.notifier).autoCheck());
  });
  await container.read(updateProvider.notifier).autoCheck();
}

/// Now, and on every return to the app (a ringing alarm opens it too).
Future<void> _watchAlarm(ProviderContainer container) async {
  Future<void> check() => container.read(alarmProvider.notifier).check();
  AppLifecycleListener(onResume: () => unawaited(check()));
  await check();
}

/// Logs home_data_ready once the two queries Home shows first have loaded.
Future<void> _markHomeData(
  ProviderContainer container,
  Future<void> firstFrame,
) async {
  try {
    await firstFrame;
    await Future.wait<Object?>([
      container.read(recentProvider.future),
      container.read(homeMixesProvider.future),
    ]).timeout(const Duration(seconds: 20));
    bootTiming.mark(BootStep.homeDataReady);
  } catch (e) {
    debugPrint('[boot] home data not ready: $e');
  }
}

/// Fallback app: shows one line of text that came from the Rust core
/// when the core or player fails to start.
class SereneApp extends StatelessWidget {
  const SereneApp({super.key, required this.greeting});

  final String greeting;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Serene',
      theme: ThemeData(colorSchemeSeed: Colors.teal, useMaterial3: true),
      home: Scaffold(
        appBar: AppBar(title: const Text('Serene')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  greeting,
                  key: const Key('core-greeting'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The real app: Serene theme and the shell. The old [SereneApp] above is only
/// the fallback when the core or player fails to start.
class SereneMusicApp extends StatelessWidget {
  const SereneMusicApp({super.key});

  @override
  Widget build(BuildContext context) {
    bootTiming.mark(BootStep.appBuilt);
    if (!_firstFrameHooked) {
      _firstFrameHooked = true;
      // The frame that draws the app, then everything deferred may start.
      afterThisFrame(() {
        bootTiming.mark(BootStep.firstFrame);
        if (!_appFirstFrame.isCompleted) _appFirstFrame.complete();
      });
    }
    return _app();
  }

  Widget _app() => PcRepaint(builder: (_) => _material());

  Widget _material() => MaterialApp(
    navigatorObservers: [AppLogRouteObserver(), ScreenWatch()],
    title: 'Serene',
    debugShowCheckedModeBanner: false,
    theme: sereneTheme(),
    // Fit the 1080 px mockup width to this phone's real width (design/fit.dart).
    // The sign-in message sits inside the fit and the launch gate (sign_in_link_messenger.dart).
    builder: (context, child) => wrapSignInLinkApp(onSignedIn: (ref) => refreshSync(ProviderScope.containerOf(ref.context, listen: false)), child: child!),
    home: isDesktop ? const PcShell() : const AppShell(),
  );
}
