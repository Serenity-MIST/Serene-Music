/// The DJ's voice on a PC: the voice Windows has built in, asked for through
/// PowerShell, so nothing has to be installed for it.
library;

import 'dart:async';
import 'dart:io';

import '../device/device_links.dart' show appLog;

/// The words come in beside the script, never inside it.
const _script = r'''
Add-Type -AssemblyName System.Speech
$v = New-Object System.Speech.Synthesis.SpeechSynthesizer
if ($env:SERENE_SAY_FILE) { $v.SetOutputToWaveFile($env:SERENE_SAY_FILE) }
$v.Speak($env:SERENE_SAY)
$v.Dispose()
''';

Process? _speaking;

/// Reads [text] aloud. True when it was all said. [file] saves it as a sound instead (tests).
Future<bool> speakOnPc(String text, {String? file}) async {
  if (!Platform.isWindows) return false;
  await stopSpeakingOnPc();
  try {
    final p = _speaking = await Process.start(
      'powershell.exe',
      const ['-NoProfile', '-NonInteractive', '-WindowStyle', 'Hidden', '-Command', _script],
      environment: {'SERENE_SAY': text, 'SERENE_SAY_FILE': ?file},
    );
    unawaited(p.stdout.drain<void>());
    unawaited(p.stderr.drain<void>());
    final code = await p.exitCode;
    if (identical(_speaking, p)) _speaking = null;
    return code == 0;
  } catch (e) {
    appLog('[dj] no voice: ${e.runtimeType}');
    return false;
  }
}

Future<void> stopSpeakingOnPc() async {
  _speaking?.kill();
  _speaking = null;
}
