/// The phone's own voice typing and reading voice. The microphone belongs to
/// the phone's voice window, so Serene needs no permission for it.
library;

import '../../ui/mobile/moments/core_hooks.dart' show VoiceInput;
import '../desktop/desktop.dart';
import '../desktop/desktop_voice.dart';
import '../device/native_bridge.dart';

/// What was said, or null (nothing heard, cancelled, or no voice typing).
Future<String?> listenOnce() async {
  try {
    final s = (await const SereneNative().call<String>('listenOnce'))?.trim();
    return s == null || s.isEmpty ? null : s;
  } catch (_) {
    return null;
  }
}

/// Reads [text] aloud. True when it was all said. The music is not lowered here.
Future<bool> speak(String text) async {
  if (isDesktop) return speakOnPc(text);
  try {
    return await const SereneNative().call<bool>('speak', {'text': text}) ?? false;
  } catch (_) {
    return false;
  }
}

class PhoneVoiceInput implements VoiceInput {
  const PhoneVoiceInput();
  @override
  bool get available => SereneNative.onAndroid;
  @override
  Future<String?> listenOnce() => _listen();
}

Future<String?> _listen() => listenOnce();
