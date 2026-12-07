/// Test tones: the fake api's streams don't exist, so the test screen swaps
/// them for short generated WAV files (a different pitch per track).
library;

import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../bridge/bridge.dart' show ResolvedStream;
import '../player/player_types.dart';

const int toneSampleRate = 44100;
const int toneChannels = 2;
const int toneBitsPerSample = 16;

/// Size of the WAV file for [seconds] of audio (44-byte header + data).
int wavFileLength(
  double seconds, {
  int sampleRate = toneSampleRate,
  int channels = toneChannels,
}) {
  return 44 +
      wavDataLength(seconds, sampleRate: sampleRate, channels: channels);
}

/// Bytes of PCM data for [seconds] of audio.
int wavDataLength(
  double seconds, {
  int sampleRate = toneSampleRate,
  int channels = toneChannels,
}) {
  return (seconds * sampleRate).round() * channels * (toneBitsPerSample ~/ 8);
}

/// The 44-byte RIFF/WAVE header for 16-bit PCM with [dataLength] data bytes.
Uint8List wavHeader(
  int dataLength, {
  int sampleRate = toneSampleRate,
  int channels = toneChannels,
}) {
  final h = ByteData(44);
  void tag(int o, String s) {
    for (var i = 0; i < 4; i++) {
      h.setUint8(o + i, s.codeUnitAt(i));
    }
  }

  final blockAlign = channels * toneBitsPerSample ~/ 8;
  tag(0, 'RIFF');
  h.setUint32(4, 36 + dataLength, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  h.setUint32(16, 16, Endian.little);
  h.setUint16(20, 1, Endian.little); // PCM
  h.setUint16(22, channels, Endian.little);
  h.setUint32(24, sampleRate, Endian.little);
  h.setUint32(28, sampleRate * blockAlign, Endian.little);
  h.setUint16(32, blockAlign, Endian.little);
  h.setUint16(34, toneBitsPerSample, Endian.little);
  tag(36, 'data');
  h.setUint32(40, dataLength, Endian.little);
  return h.buffer.asUint8List();
}

/// A pitch (Hz) for a track id: stable, spread over a pentatonic-ish range.
double pitchForTrack(String trackId) {
  const notes = [220.0, 246.94, 277.18, 329.63, 369.99, 440.0, 493.88, 554.37];
  var h = 0;
  for (final c in trackId.codeUnits) {
    h = (h * 31 + c) & 0x7fffffff;
  }
  return notes[h % notes.length];
}

/// Builds a whole WAV file in memory: sine at [frequency] with a linear fade
/// of [fadeMs] at each end.
Uint8List buildToneWav({
  required double frequency,
  double seconds = 20,
  int fadeMs = 50,
  double amplitude = 0.3,
}) {
  final frames = (seconds * toneSampleRate).round();
  final dataLen = frames * toneChannels * 2;
  final out = Uint8List(44 + dataLen);
  out.setRange(0, 44, wavHeader(dataLen));
  final bd = ByteData.sublistView(out);
  final fadeFrames = (fadeMs * toneSampleRate / 1000).round();
  for (var i = 0; i < frames; i++) {
    var gain = amplitude;
    if (i < fadeFrames) gain *= i / fadeFrames;
    final fromEnd = frames - 1 - i;
    if (fromEnd < fadeFrames) gain *= fromEnd / fadeFrames;
    final v =
        (math.sin(2 * math.pi * frequency * i / toneSampleRate) * gain * 32767)
            .round();
    final o = 44 + i * 4;
    bd.setInt16(o, v, Endian.little);
    bd.setInt16(o + 2, v, Endian.little);
  }
  return out;
}

String _safeName(String id) => id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');

/// Writes (or reuses) the tone file for [trackId] in the temp dir.
Future<File> toneFileFor(String trackId, {double seconds = 20}) async {
  final dir = Directory(
    '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}serene_tones',
  );
  await dir.create(recursive: true);
  final f = File(
    '${dir.path}${Platform.pathSeparator}${_safeName(trackId)}.wav',
  );
  if (await f.exists() && await f.length() == wavFileLength(seconds)) return f;
  await f.writeAsBytes(
    buildToneWav(frequency: pitchForTrack(trackId), seconds: seconds),
    flush: true,
  );
  return f;
}

/// Maps fake `stream.example.com` links, and `file://` paths that don't
/// exist, to a tone file. Anything else plays as it is (returns null).
StreamOverride testToneOverride() {
  return (ResolvedStream stream) async {
    try {
      final uri = Uri.tryParse(stream.url);
      if (uri == null) return null;
      var fake = uri.host == 'stream.example.com';
      if (!fake && uri.scheme == 'file') {
        fake = !File(uri.toFilePath()).existsSync();
      }
      if (!fake) return null;
      final f = await toneFileFor(stream.trackId);
      return (url: f.uri.toString(), headers: const <String, String>{});
    } catch (e) {
      debugPrint('test tone override failed: $e');
      return null;
    }
  };
}
