/// SHA-256 in plain Dart (no package), streaming so a big APK is never held in memory.
library;

import 'dart:io';
import 'dart:typed_data';

const _k = <int>[
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

/// Feed bytes with [add], then read the hex digest with [finish].
class Sha256Sink {
  final _h = Uint32List.fromList([0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]);
  final _buf = Uint8List(64);
  final _w = Uint32List(64);
  int _n = 0;
  int _len = 0;

  static int _rotr(int x, int n) => ((x >>> n) | (x << (32 - n))) & 0xffffffff;

  void _block(Uint8List b, int off) {
    for (var i = 0; i < 16; i++) {
      final j = off + i * 4;
      _w[i] = (b[j] << 24) | (b[j + 1] << 16) | (b[j + 2] << 8) | b[j + 3];
    }
    for (var i = 16; i < 64; i++) {
      final a = _w[i - 15], c = _w[i - 2];
      final s0 = _rotr(a, 7) ^ _rotr(a, 18) ^ (a >>> 3);
      final s1 = _rotr(c, 17) ^ _rotr(c, 19) ^ (c >>> 10);
      _w[i] = (_w[i - 16] + s0 + _w[i - 7] + s1) & 0xffffffff;
    }
    var a = _h[0], b2 = _h[1], c = _h[2], d = _h[3], e = _h[4], f = _h[5], g = _h[6], h = _h[7];
    for (var i = 0; i < 64; i++) {
      final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final t1 = (h + s1 + ch + _k[i] + _w[i]) & 0xffffffff;
      final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
      final maj = (a & b2) ^ (a & c) ^ (b2 & c);
      final t2 = (s0 + maj) & 0xffffffff;
      h = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b2;
      b2 = a;
      a = (t1 + t2) & 0xffffffff;
    }
    _h[0] += a;
    _h[1] += b2;
    _h[2] += c;
    _h[3] += d;
    _h[4] += e;
    _h[5] += f;
    _h[6] += g;
    _h[7] += h;
  }

  void add(List<int> data) {
    final bytes = data is Uint8List ? data : Uint8List.fromList(data);
    _len += bytes.length;
    var i = 0;
    if (_n > 0) {
      while (i < bytes.length && _n < 64) {
        _buf[_n++] = bytes[i++];
      }
      if (_n == 64) {
        _block(_buf, 0);
        _n = 0;
      }
    }
    while (i + 64 <= bytes.length) {
      _block(bytes, i);
      i += 64;
    }
    while (i < bytes.length) {
      _buf[_n++] = bytes[i++];
    }
  }

  String finish() {
    final bits = _len * 8;
    _buf[_n++] = 0x80;
    if (_n > 56) {
      while (_n < 64) {
        _buf[_n++] = 0;
      }
      _block(_buf, 0);
      _n = 0;
    }
    while (_n < 56) {
      _buf[_n++] = 0;
    }
    for (var i = 7; i >= 0; i--) {
      _buf[_n++] = (bits >> (i * 8)) & 0xff;
    }
    _block(_buf, 0);
    return [for (final v in _h) v.toRadixString(16).padLeft(8, '0')].join();
  }
}

String sha256Hex(List<int> data) => (Sha256Sink()..add(data)).finish();

Future<String> sha256OfFile(File f) async {
  final sink = Sha256Sink();
  await for (final chunk in f.openRead()) {
    sink.add(chunk);
  }
  return sink.finish();
}
