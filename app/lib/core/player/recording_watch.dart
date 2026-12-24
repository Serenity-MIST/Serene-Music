/// Tells when another app starts or stops using the microphone.
library;

import 'dart:async';

import 'package:flutter/services.dart';

import '../../diagnostics/app_log.dart';

const MethodChannel _channel = MethodChannel('music.serene/recording');

/// True when another app starts recording, false when it stops. The Android
/// side is RecordingWatch.kt; nothing comes on other systems.
Stream<bool> get recordingChanges {
  final out = StreamController<bool>();
  _channel.setMethodCallHandler((call) async {
    if (call.method != 'recording') return;
    final a = (call.arguments as Map).cast<String, Object?>();
    final on = a['active'] == true;
    AppLog.line('audio', on ? 'another app started recording (microphone use: ${a['sources']})' : 'the recording ended');
    out.add(on);
  });
  return out.stream;
}
