import 'dart:async';

import 'package:flutter/foundation.dart';

import '../bridge/bridge.dart';
import 'device_info.dart';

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

/// Handles serene://auth links: the one that launched the app, and any that
/// arrive while it runs. Safe to call more than once.
void startSignInLinkListener() {
  if (_listening) return;
  _listening = true;
  SereneDevice.channel.setMethodCallHandler((call) async {
    if (call.method == 'onLink' && call.arguments is String) {
      await _handleLink(call.arguments as String);
    }
  });
  unawaited(() async {
    try {
      final link = await SereneDevice.channel.invokeMethod<String>(
        'initialLink',
      );
      if (link != null) await _handleLink(link);
    } catch (e) {
      debugPrint('initial link failed: $e');
    }
  }());
}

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
    await complete(url);
    _publish('signedIn');
  } catch (e) {
    debugPrint('sign-in link failed: $e');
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
