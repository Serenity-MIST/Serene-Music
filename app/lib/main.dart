import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import 'core/alarm/alarm.dart';
import 'core/bridge/bridge.dart';
import 'core/device/device_links.dart';
import 'core/player/bootstrap.dart';
import 'core/player/player_providers.dart';
import 'core/start_core.dart';
import 'core/state/bundled_plugins.dart';
import 'core/state/startup.dart';
import 'design/design.dart';
import 'diagnostics/crash_log.dart';
import 'ui/mobile/shell/shell.dart';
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

Future<void> main() async {
  await runZonedGuarded(_main, reportCrash);
}

Future<void> _main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await _installCrashHandlers();
  String greeting;
  try {
    await initRustCore();
    greeting = coreGreeting();
  } catch (e, s) {
    reportCrash(e, s);
    greeting = 'Rust core failed to load: $e';
    runApp(SereneApp(greeting: greeting));
    return;
  }

  try {
    await startSereneCore();
    // Free song-info plugins that ship in the app: installed on first start
    // so search works at once. No audio source ships; people add their own.
    await installBundledPlugins().timeout(
      const Duration(seconds: 20),
      onTimeout: () => debugPrint('bundled plugins: timed out'),
    );
    final player = await startPlayerCore();
    final container = ProviderContainer(
      overrides: [serenePlayerProvider.overrideWithValue(player)],
    );
    runApp(UncontrolledProviderScope(
      container: container,
      child: const SereneMusicApp(),
    ));
    try {
      await container.read(sereneAlarmProvider).requestNotificationPermission();
    } catch (e) {
      debugPrint('notification permission request failed: $e');
    }
    await runStartup(container);
    startSignInLinkListener();
    unawaited(container.read(updateProvider.notifier).autoCheck());
  } catch (e, s) {
    reportCrash(e, s);
    runApp(SereneApp(greeting: '$greeting\nPlayer failed to start: $e'));
  }
}

/// A1 smoke-test app: shows one line of text that came from the Rust core,
/// and (when the player is up) a button to the player test screen.
class SereneApp extends StatelessWidget {
  const SereneApp({super.key, required this.greeting, this.playerReady = false});

  final String greeting;
  final bool playerReady;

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
  Widget build(BuildContext context) => MaterialApp(
    title: 'Serene',
    debugShowCheckedModeBanner: false,
    theme: sereneTheme(),
    // Fit the 1080 px mockup width to this phone's real width (design/fit.dart).
    builder: (context, child) => SereneFit(child: SereneLaunchGate(child: child!)),
    home: const AppShell(),
  );
}
