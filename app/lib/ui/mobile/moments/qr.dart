/// A small QR encoder: byte mode, error correction level M, versions 1 to 10
/// (up to 213 bytes), all eight masks chosen by the standard penalty score.
/// No package needed; checked in test/ui/moments/qr_test.dart.
library;

import 'dart:convert';

/// Data layout per version at level M: (ecc bytes per block, blocks of the
/// first size, data bytes in each, blocks of the second size, data bytes).
const qrBlocksM = <(int, int, int, int, int)>[
  (10, 1, 16, 0, 0),
  (16, 1, 28, 0, 0),
  (26, 1, 44, 0, 0),
  (18, 2, 32, 0, 0),
  (24, 2, 43, 0, 0),
  (16, 4, 27, 0, 0),
  (18, 4, 31, 0, 0),
  (22, 2, 38, 2, 39),
  (22, 3, 36, 2, 37),
  (26, 4, 43, 1, 44),
];

const qrAlignment = <List<int>>[
  [], [6, 18], [6, 22], [6, 26], [6, 30], [6, 34], [6, 22, 38], [6, 24, 42], [6, 26, 46], [6, 28, 50],
];

int qrDataBytes(int version) {
  final b = qrBlocksM[version - 1];
  return b.$2 * b.$3 + b.$4 * b.$5;
}

/// Bytes of text that fit in [version].
int qrCapacity(int version) => qrDataBytes(version) - (version < 10 ? 2 : 3);

class QrCode {
  QrCode._(this.version, this.mask, this.modules);
  final int version;
  final int mask;

  /// `modules[row][column]`, true = dark. No quiet zone.
  final List<List<bool>> modules;
  int get size => modules.length;

  /// Encodes [text] (UTF-8). Throws [ArgumentError] when it does not fit.
  /// [mask] forces one mask (tests); otherwise the lowest penalty wins.
  factory QrCode.encode(String text, {int? version, int? mask}) {
    final bytes = utf8.encode(text);
    final v = version ?? [for (var i = 1; i <= 10; i++) i].firstWhere((i) => bytes.length <= qrCapacity(i), orElse: () => 0);
    if (v < 1 || v > 10 || bytes.length > qrCapacity(v)) {
      throw ArgumentError('Too long for a QR code here (${bytes.length} bytes).');
    }
    final base = _Grid(v)..drawFunctionPatterns();
    base.drawData(_codewords(bytes, v));
    var best = mask ?? 0;
    if (mask == null) {
      var score = -1;
      for (var m = 0; m < 8; m++) {
        final s = qrPenalty(base.finished(m));
        if (score < 0 || s < score) {
          score = s;
          best = m;
        }
      }
    }
    return QrCode._(v, best, base.finished(best));
  }
}

/// The data bytes then the ecc bytes, interleaved across blocks.
List<int> _codewords(List<int> bytes, int version) {
  final bits = <int>[];
  void put(int value, int length) {
    for (var i = length - 1; i >= 0; i--) {
      bits.add((value >> i) & 1);
    }
  }

  put(4, 4); // byte mode
  put(bytes.length, version < 10 ? 8 : 16);
  for (final b in bytes) {
    put(b, 8);
  }
  final total = qrDataBytes(version);
  for (var i = 0; i < 4 && bits.length < total * 8; i++) {
    bits.add(0);
  }
  while (bits.length % 8 != 0) {
    bits.add(0);
  }
  final data = <int>[
    for (var i = 0; i < bits.length; i += 8) bits.sublist(i, i + 8).fold(0, (a, b) => (a << 1) | b),
  ];
  for (var pad = 0; data.length < total; pad++) {
    data.add(pad.isEven ? 0xEC : 0x11);
  }

  final (ecc, n1, d1, n2, d2) = qrBlocksM[version - 1];
  final blocks = <List<int>>[];
  final eccs = <List<int>>[];
  var at = 0;
  for (var i = 0; i < n1 + n2; i++) {
    final len = i < n1 ? d1 : d2;
    final block = data.sublist(at, at + len);
    at += len;
    blocks.add(block);
    eccs.add(reedSolomon(block, ecc));
  }
  return [
    for (var i = 0; i < (n2 > 0 ? d2 : d1); i++)
      for (final b in blocks)
        if (i < b.length) b[i],
    for (var i = 0; i < ecc; i++)
      for (final e in eccs) e[i],
  ];
}

/// Multiplication in GF(256) with the QR polynomial 0x11D.
int gfMultiply(int a, int b) {
  var r = 0;
  for (var i = 7; i >= 0; i--) {
    r = (r << 1) ^ ((r >> 7) * 0x11D);
    r ^= ((b >> i) & 1) * a;
  }
  return r;
}

/// The [count] error correction bytes of [data].
List<int> reedSolomon(List<int> data, int count) {
  // Generator polynomial: product of (x - 2^i).
  final gen = List<int>.filled(count, 0)..[count - 1] = 1;
  var root = 1;
  for (var i = 0; i < count; i++) {
    for (var j = 0; j < count; j++) {
      gen[j] = gfMultiply(gen[j], root);
      if (j + 1 < count) gen[j] ^= gen[j + 1];
    }
    root = gfMultiply(root, 2);
  }
  final rem = List<int>.filled(count, 0, growable: true);
  for (final b in data) {
    final factor = b ^ rem.removeAt(0);
    rem.add(0);
    for (var i = 0; i < count; i++) {
      rem[i] ^= gfMultiply(gen[i], factor);
    }
  }
  return rem;
}

/// The 15 format bits for level M and [mask].
int qrFormatBits(int mask) {
  final data = mask; // level M is 00
  var rem = data;
  for (var i = 0; i < 10; i++) {
    rem = (rem << 1) ^ ((rem >> 9) * 0x537);
  }
  return ((data << 10) | rem) ^ 0x5412;
}

/// The 18 version bits (version 7 and up).
int qrVersionBits(int version) {
  var rem = version;
  for (var i = 0; i < 12; i++) {
    rem = (rem << 1) ^ ((rem >> 11) * 0x1F25);
  }
  return (version << 12) | rem;
}

/// Whether mask [m] flips the data module at [row], [col].
bool qrMaskBit(int m, int row, int col) => switch (m) {
  0 => (row + col) % 2 == 0,
  1 => row % 2 == 0,
  2 => col % 3 == 0,
  3 => (row + col) % 3 == 0,
  4 => (row ~/ 2 + col ~/ 3) % 2 == 0,
  5 => (row * col) % 2 + (row * col) % 3 == 0,
  6 => ((row * col) % 2 + (row * col) % 3) % 2 == 0,
  _ => ((row + col) % 2 + (row * col) % 3) % 2 == 0,
};

class _Grid {
  _Grid(this.version) : size = version * 4 + 17 {
    dark = List.generate(size, (_) => List<bool>.filled(size, false));
    reserved = List.generate(size, (_) => List<bool>.filled(size, false));
  }
  final int version;
  final int size;
  late final List<List<bool>> dark;
  late final List<List<bool>> reserved;

  void set(int row, int col, bool v) {
    dark[row][col] = v;
    reserved[row][col] = true;
  }

  void drawFunctionPatterns() {
    for (var i = 0; i < size; i++) {
      set(6, i, i.isEven);
      set(i, 6, i.isEven);
    }
    for (final (r, c) in [(3, 3), (3, size - 4), (size - 4, 3)]) {
      for (var dr = -4; dr <= 4; dr++) {
        for (var dc = -4; dc <= 4; dc++) {
          final row = r + dr, col = c + dc;
          if (row < 0 || row >= size || col < 0 || col >= size) continue;
          final d = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
          set(row, col, d != 2 && d != 4);
        }
      }
    }
    final at = qrAlignment[version - 1];
    for (var i = 0; i < at.length; i++) {
      for (var j = 0; j < at.length; j++) {
        final last = at.length - 1;
        if ((i == 0 && j == 0) || (i == 0 && j == last) || (i == last && j == 0)) continue;
        for (var dr = -2; dr <= 2; dr++) {
          for (var dc = -2; dc <= 2; dc++) {
            final d = dr.abs() > dc.abs() ? dr.abs() : dc.abs();
            set(at[i] + dr, at[j] + dc, d != 1);
          }
        }
      }
    }
    drawFormat(0); // reserves the places; the real bits come with the mask
    if (version >= 7) {
      final bits = qrVersionBits(version);
      for (var i = 0; i < 18; i++) {
        final v = (bits >> i) & 1 == 1;
        final a = size - 11 + i % 3, b = i ~/ 3;
        set(b, a, v);
        set(a, b, v);
      }
    }
  }

  void drawFormat(int mask) {
    final bits = qrFormatBits(mask);
    bool bit(int i) => (bits >> i) & 1 == 1;
    for (var i = 0; i <= 5; i++) {
      set(i, 8, bit(i));
    }
    set(7, 8, bit(6));
    set(8, 8, bit(7));
    set(8, 7, bit(8));
    for (var i = 9; i < 15; i++) {
      set(8, 14 - i, bit(i));
    }
    for (var i = 0; i < 8; i++) {
      set(8, size - 1 - i, bit(i));
    }
    for (var i = 8; i < 15; i++) {
      set(size - 15 + i, 8, bit(i));
    }
    set(size - 8, 8, true); // the always dark module
  }

  /// Zigzag placement, two columns at a time from the right.
  void drawData(List<int> words) {
    var i = 0;
    for (var right = size - 1; right >= 1; right -= 2) {
      if (right == 6) right = 5;
      for (var step = 0; step < size; step++) {
        final upward = (right + 1) & 2 == 0;
        final row = upward ? size - 1 - step : step;
        for (var j = 0; j < 2; j++) {
          final col = right - j;
          if (reserved[row][col]) continue;
          if (i < words.length * 8) {
            dark[row][col] = (words[i >> 3] >> (7 - (i & 7))) & 1 == 1;
            i++;
          }
        }
      }
    }
  }

  List<List<bool>> finished(int mask) {
    drawFormat(mask);
    return List.generate(size, (r) => List.generate(size, (c) => reserved[r][c] ? dark[r][c] : dark[r][c] != qrMaskBit(mask, r, c)));
  }
}

/// The standard four penalty rules.
int qrPenalty(List<List<bool>> m) {
  final n = m.length;
  var score = 0;
  // 1 and 3: runs and finder-like patterns, in rows then columns.
  const finder = [true, false, true, true, true, false, true];
  for (var pass = 0; pass < 2; pass++) {
    bool at(int i, int j) => pass == 0 ? m[i][j] : m[j][i];
    for (var i = 0; i < n; i++) {
      var run = 1;
      for (var j = 1; j <= n; j++) {
        if (j < n && at(i, j) == at(i, j - 1)) {
          run++;
        } else {
          if (run >= 5) score += run - 2;
          run = 1;
        }
      }
      bool light(int j) => j < 0 || j >= n || !at(i, j);
      for (var j = 0; j + 7 <= n; j++) {
        var hit = true;
        for (var k = 0; k < 7 && hit; k++) {
          hit = at(i, j + k) == finder[k];
        }
        if (!hit) continue;
        final before = [1, 2, 3, 4].every((k) => light(j - k));
        final after = [7, 8, 9, 10].every((k) => light(j + k));
        if (before || after) score += 40;
      }
    }
  }
  // 2: 2x2 blocks of one colour.
  var darkCount = 0;
  for (var r = 0; r < n; r++) {
    for (var c = 0; c < n; c++) {
      if (m[r][c]) darkCount++;
      if (r + 1 < n && c + 1 < n && m[r][c] == m[r][c + 1] && m[r][c] == m[r + 1][c] && m[r][c] == m[r + 1][c + 1]) score += 3;
    }
  }
  // 4: how far the share of dark modules is from a half, in 5% steps.
  final total = n * n;
  score += (((darkCount * 20 - total * 10).abs() + total - 1) ~/ total - 1) * 10;
  return score;
}
