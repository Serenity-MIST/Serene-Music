import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../bridge/bridge.dart';
import '../desktop/desktop.dart';
import 'device_info.dart';
import '../../diagnostics/app_log.dart' show AppLog;
import 'screen_up.dart';

/// Result of asking for permission to read audio files.
enum AudioPermission { granted, denied, permanentlyDenied }

/// Maps the string sent by the Android side to [AudioPermission].
/// Anything unknown counts as denied, never granted.
AudioPermission audioPermissionFromString(String? s) => switch (s) {
  'granted' => AudioPermission.granted,
  'permanentlyDenied' => AudioPermission.permanentlyDenied,
  _ => AudioPermission.denied,
};

Future<AudioPermission> requestAudioPermission() async {
  if (isDesktop) return AudioPermission.granted; // a PC has nothing to ask
  try {
    final s = await SereneDevice.channel.invokeMethod<String>(
      'requestAudioPermission',
    );
    return audioPermissionFromString(s);
  } catch (e) {
    debugPrint('audio permission request failed: $e');
    return AudioPermission.denied;
  }
}

/// May Serene read the music on this device? Only looks, never asks.
Future<bool> hasAudioPermission() async {
  if (isDesktop) return true;
  try {
    return await SereneDevice.channel.invokeMethod<bool>('hasAudioPermission') ?? false;
  } catch (_) {
    return false;
  }
}

/// Opens this app's page in Android settings (to turn a permission back on).
Future<void> openAppSettings() async {
  try {
    await SereneDevice.channel.invokeMethod<void>('openAppSettings');
  } catch (e) {
    debugPrint('open app settings failed: $e');
  }
}

final StreamController<String> _results = StreamController<String>.broadcast();
bool _listening = false;

/// Emits 'signedIn' after a sign-in link works, or the friendly error text.
Stream<String> get signInLinkResults => _results.stream;

final StreamController<int> _networkDrops = StreamController<int>.broadcast();

/// Debug builds only: "pretend the network is gone for N seconds" requests
/// from the adb hook. Never emits in a release build.
Stream<int> get networkDropRequests => _networkDrops.stream;

/// Shows one plain message through the always-mounted [SignInLinkMessenger]
/// (it calls `showSereneMessage`), for code with no BuildContext, such as
/// the player.
void publishAppMessage(String text, {({String label, void Function() run})? action}) {
  _pending = text;
  _pendingAction = action;
  _results.add(text);
}

({String label, void Function() run})? _pendingAction;

/// The button that goes with the message just taken, if it has one (clears it).
({String label, void Function() run})? takeAppMessageAction() {
  final a = _pendingAction;
  _pendingAction = null;
  return a;
}

/// Handles serene://auth links: the one that launched the app, and any that
/// arrive while it runs. Safe to call more than once.
void startSignInLinkListener() {
  if (_listening) return;
  _listening = true;
  Future<String?> initialLink() => SereneDevice.channel.invokeMethod<String>('initialLink');
  SereneDevice.channel.setMethodCallHandler((call) async {
    // The screen was opened by a link while the app already ran without it (music playing).
    if (call.method == 'linkWaiting') {
      final link = await initialLink();
      if (link != null) {
        appLog('sign-in link received (screen opened again)');
        await _handleLink(link);
      }
      return;
    }
    if (call.method == 'onLink' && call.arguments is String) {
      appLog('sign-in link received (while running)');
      await _handleLink(call.arguments as String);
    } else if (call.method == 'networkDrop' && !kReleaseMode) {
      // Debug-only test hook (adb broadcast, see SereneActivity.kt).
      final seconds = call.arguments is int ? call.arguments as int : 20;
      appLog('[player] network drop hook: asked for $seconds s');
      _networkDrops.add(seconds);
    }
  });
  unawaited(() async {
    try {
      final link = await askScreen(
        'sign-in link at start',
        initialLink,
        later: (link) async {
          appLog(link == null ? 'no sign-in link' : 'sign-in link received (screen opened)');
          if (link != null) await _handleLink(link);
        },
      );
      appLog(
        link == null
            ? 'no sign-in link at start'
            : 'sign-in link received (at start)',
      );
      if (link != null) await _handleLink(link);
    } catch (e) {
      appLog('initial link failed: $e');
    }
  }());
}

/// Writes an "[app] ..." line next to the core's log (`files/core-log.txt`),
/// the same way the player does, so a phone run shows where a link stopped.
/// One append-mode write per line, flushed. The core opens the same file in
/// append mode and trims it only once, at start-up, so neither overwrites
/// the other.
void appLog(String line) {
  final text = '[app] ${AppLog.redact(line)}';
  debugPrint(text);
  if (AppLog.file != null) return; // the app's own log has it
  try {
    getApplicationSupportDirectory()
        .then((dir) {
          final t = DateTime.now().toIso8601String().substring(11, 23);
          return File(
            '${dir.path}${Platform.pathSeparator}core-log.txt',
          ).writeAsString('$t $text\n', mode: FileMode.append, flush: true);
        })
        .ignore();
  } catch (_) {
    /* logging never breaks the app */
  }
}

const Duration _completeTimeout = Duration(seconds: 30);

const String _linkFailedText = "That sign-in link didn't work. Try again.";

String? _pending;

/// The latest sign-in link result nobody has taken yet. A link that cold
/// starts the app finishes before the Profile screen listens, so the result
/// waits here.
String? get pendingSignInLinkResult => _pending;

/// Returns the pending sign-in link result and clears it.
String? takeSignInLinkResult() {
  final r = _pending;
  _pending = null;
  return r;
}

/// True when the text is empty or looks like a raw error, not friendly words.
bool _looksRaw(String s) {
  final t = s.trim();
  if (t.isEmpty) return true;
  return RegExp(
    r'Exception|Error:|PanicException|StackTrace|^\w+Error\b|#error|\bat \S+\.dart',
    caseSensitive: false,
  ).hasMatch(t);
}

String _friendlyLinkError(Object e, String Function(String) friendly) {
  try {
    final text = friendly(e.toString());
    return _looksRaw(text) ? _linkFailedText : text;
  } catch (_) {
    return _linkFailedText;
  }
}

void _publish(String result) {
  appLog('sign-in link result published: $result');
  _pending = result;
  _results.add(result);
}

Future<void> _handleLink(String url) => _handleLinkWith(
  url,
  (u) => completeSignInLink(url: u),
  (raw) => friendlyError(raw: raw),
);

Future<void> _handleLinkWith(
  String url,
  Future<void> Function(String) complete,
  String Function(String) friendly,
) async {
  if (!url.startsWith('serene://auth')) return;
  try {
    // The core call must never leave the person with no message.
    await complete(url).timeout(_completeTimeout);
    _publish('signedIn');
  } catch (e) {
    appLog('sign-in link failed: $e');
    _publish(_friendlyLinkError(e, friendly));
  }
}

/// Runs the link handler with fakes, so tests never touch the bridge.
@visibleForTesting
Future<void> handleSignInLinkForTest(
  String url,
  Future<void> Function(String) complete, {
  String Function(String)? friendly,
}) => _handleLinkWith(url, complete, friendly ?? (raw) => raw);

/// Clears the pending result (tests only).
@visibleForTesting
void resetSignInLinkStateForTest() => _pending = null;
