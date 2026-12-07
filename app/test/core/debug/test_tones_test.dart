import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/debug/test_tones.dart';

void main() {
  test('wav length maths', () {
    expect(wavDataLength(1), 44100 * 2 * 2);
    expect(wavFileLength(20), 44 + 20 * 44100 * 4);
  });

  test('wav header fields', () {
    final h = ByteData.sublistView(wavHeader(1000));
    String tag(int o) =>
        String.fromCharCodes([for (var i = 0; i < 4; i++) h.getUint8(o + i)]);
    expect(tag(0), 'RIFF');
    expect(tag(8), 'WAVE');
    expect(tag(12), 'fmt ');
    expect(tag(36), 'data');
    expect(h.getUint32(4, Endian.little), 1036);
    expect(h.getUint16(22, Endian.little), 2);
    expect(h.getUint32(24, Endian.little), 44100);
    expect(h.getUint32(28, Endian.little), 44100 * 4);
    expect(h.getUint16(32, Endian.little), 4);
    expect(h.getUint16(34, Endian.little), 16);
    expect(h.getUint32(40, Endian.little), 1000);
  });

  test('built tone has right size and silent, faded ends', () {
    final wav = buildToneWav(frequency: 440, seconds: 1);
    expect(wav.length, wavFileLength(1));
    final bd = ByteData.sublistView(wav);
    expect(bd.getInt16(44, Endian.little), 0);
    expect(bd.getInt16(wav.length - 4, Endian.little), 0);
    var peak = 0;
    for (var o = 44; o < wav.length; o += 4) {
      final v = bd.getInt16(o, Endian.little).abs();
      if (v > peak) peak = v;
    }
    expect(peak, greaterThan(5000));
    expect(peak, lessThan(32767));
  });

  test('pitch is stable per track and differs between tracks', () {
    expect(pitchForTrack('a'), pitchForTrack('a'));
    final pitches = {
      for (final id in ['a', 'b', 'c', 'd']) pitchForTrack(id),
    };
    expect(pitches.length, greaterThan(1));
  });
}
