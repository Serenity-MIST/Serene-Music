// The QR encoder against reference matrices made with another encoder (the Python
// `qrcode` library, byte mode, level M, fixed version and mask), and against a small decoder
// written here: format info, unmasking, zigzag, de-interleave, Reed-Solomon.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/moments/qr.dart';

// (text, version, mask, rows as hex numbers, one bit per module, left = high bit)
const reference = <(String, int, int, String)>[
  ('hi', 1, 0, '1fc37f 105e41 17475d 174a5d 175f5d 104a41 1fd57f 400 154d12 1606af 176ef 5abba 1a5ee4 1047 1fc913 104c47 175d55 174eaa 175eed 104fba 1fdaef'),
  ('http://192.168.43.1:8080/', 2, 3, '1fd787f 1050941 1747b5d 1754b5d 174d25d 104a941 1fd557f 1c100 16e604b 1230c82 1572cb0 3bca7c 14d877 d07ad1 b4a9c6 1586209 1ccfff 14f11 1fd015f 105d510 17461f1 1757f77 175665e 1044a14 1fd0aff'),
  ('AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA', 4, 5, '1fca6ee7f 1058d5041 1754a0d5d 175e1115d 174c2585d 104015041 1fd55557f 1640500 105a60dce 1c8d44475 c743580e e224058e 1cfdfbb7f d8755024 7cdf580e c87511df 1b6f60da4 1b2395024 d9aeed5 18b00058e 19c8a0da4 1218c4475 16e5f580e 11b14058c 1e73bbbfc 1dd5114 1fcdf595e 1045d131f 174e60df4 1742d5387 174d2efd7 104cc052c 1fd920fa6'),
  ('Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene Serene ', 7, 2, '1fcba208c17f 1044fd34ca41 17545c835a5d 1751f6d0235d 1757e3f9f75d 1059d51a0841 1fd55555557f 105d1bd100 17c7f5f8e37c 1b04c0353bd dc83435355e 14910b3bf53f adbfd7aece0 50ef348e387 187d4dfcaf46 1b8b0e2f5bbe 18781dd4848e 15b0230be3b5 1ace57362e60 ea07600e10e 3f55ffce3f2 1b132d1ac31d 95d6b560f5e 15122113591d bf1c9f06ff8 d3ac6e8e00a 1963b1a8eda2 17bc61b353af ad0fc3420b2 786143bf885 feb60850d0a a927cf9d24f 1fd61c08e1b0 a25ebd0d38d 166f934b4be f23dd3b94dd 135af1fa0df3 1bb518e117 1fcd5b5c2d52 105a2713511e 175249fca1f2 1753bf9bd0df 175394d60f4e 1043bd4bea84 1fd27ef8e942'),
  ('xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx', 9, 6, '1fd697c077d47f 10558d4aac4641 1758dbe719ca5d 17427de4767d5d 17558a5f52ec5d 1042443118cc41 1fd5555555557f 56b1116b000 13f8d25f6f9597 1eb92682fddfd2 56211c416b164 1c1ba059306909 16d79b729ddcd2 11aab6cbb94d9b 8fb08a9706a09 131e297d26202d f47093bf14e9b 102c9ea64796f6 34161cd26232d 38227b4060264 e5771d64fc5f6 fa81fc3dd8fd2 2c221d6065164 71a597bb16d09 9f2ff5fdfd5f2 1f1602d1fb471b 11547795b16f59 b1a935112211d 19f7e51fe94ffb 3b23d8d5f9456 14d132bc0222fd 2b3311646b005 177c376bcf96a5 5a27cac5ddd72 18f822f146b234 d0b2973b86ba9 9f29f47d9df82 a96dee1fd4f3b 136e3e1cbc6959 b99c71722728d 187a734ef9edcb 107af4c4f3456 1bcd2db822707d c02131e05b8c4 264bb7f4e93f6 171391dcd912 1fd940b504bd54 10569bd1a06919 175682dffdddf2 17533d84d94f6a 174b8726a069fa 1046da61a220dd 1fd01215b94e68'),
  ('zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz', 10, 4, '1fd29af5e85ee7f 10425441ac1a241 174f53b4f94fe5d 175e6c55e85e25d 175d90ffe85ea5d 10519c446c1ac41 1fd55555555557f 1c9ebc794fb00 11730ba7d7a16f9 68d3cf9e85eb50 14e03b653e53ee 1fdeb8f94fb41 4e33b2217a16aa 118d4c39e85eb50 2c2237653e53ee 1bee38f94fb42 263ba2217a16a9 158dad39e85eb50 4c60db653e53ee 61bd378f94fb41 342bbe217a16aa 1583ac39e85eb50 155f00b653e53ee e2add78f94fb41 370b7e217a16aa 588a939e85eb50 15feccbfd3e53fe 171b1a74794f911 1f52bbed57a155a 19188d34685eb10 5fe8cbfd3e51fe 3285abe794f9e1 bc2ebe717a15ba 918fdbe285eba1 25ecc7e13e51af 1108a3e794f9e0 bcee92717a15bb d10ecfe285eba0 65ef03e13e51ae 6148efe794f9e1 b40ec2717a15ba c90ecbe285eba0 6d5f13e13e51ae f1985fe794f9e1 1357ed2717a15ba d17ecbe285eba0 14c7fb3e13e51ae 1f18c9fe794f9e1 74452fd7a15fa 17acb4685e910 1fd65b3553e515e 104869f4794fb11 175485e7d7a17fa 1747acb3285eab3 17468bb5d3e505c 10402976394fba0 1fd466e597a1419'),
];

List<String> hexRows(List<List<bool>> m) => [
  for (final r in m) r.fold(BigInt.zero, (a, b) => (a << 1) | (b ? BigInt.one : BigInt.zero)).toRadixString(16),
];

/// Function-pattern map, worked out here on its own.
bool isFunction(int v, int r, int c) {
  final n = v * 4 + 17;
  if (r == 6 || c == 6) return true;
  if (r < 9 && c < 9) return true;
  if (r < 9 && c >= n - 8) return true;
  if (r >= n - 8 && c < 9) return true;
  if (v >= 7 && ((r < 6 && c >= n - 11) || (c < 6 && r >= n - 11))) return true;
  final at = qrAlignment[v - 1];
  for (final a in at) {
    for (final b in at) {
      if ((a == 6 && b == 6) || (a == 6 && b == at.last) || (a == at.last && b == 6)) continue;
      if ((r - a).abs() <= 2 && (c - b).abs() <= 2) return true;
    }
  }
  return false;
}

/// Reads the text back out of a matrix, checking format info and every block's syndromes.
String decode(List<List<bool>> m) {
  final n = m.length;
  final v = (n - 17) ~/ 4;
  int bits(List<(int, int)> at) {
    var x = 0;
    for (var i = 0; i < at.length; i++) {
      if (m[at[i].$1][at[i].$2]) x |= 1 << i;
    }
    return x;
  }

  final first = bits([for (var i = 0; i <= 5; i++) (i, 8), (7, 8), (8, 8), (8, 7), for (var i = 9; i < 15; i++) (8, 14 - i)]);
  final second = bits([for (var i = 0; i < 8; i++) (8, n - 1 - i), for (var i = 8; i < 15; i++) (n - 15 + i, 8)]);
  expect(first, second, reason: 'the two format copies agree');
  expect(m[n - 8][8], isTrue);
  var rem = first ^ 0x5412;
  for (var i = 14; i >= 10; i--) {
    if ((rem >> i) & 1 == 1) rem ^= 0x537 << (i - 10);
  }
  expect(rem, 0, reason: 'format info is a valid BCH word');
  final level = (first ^ 0x5412) >> 13;
  final mask = ((first ^ 0x5412) >> 10) & 7;
  expect(level, 0, reason: 'level M');

  final (ecc, n1, d1, n2, d2) = qrBlocksM[v - 1];
  final total = qrDataBytes(v) + ecc * (n1 + n2);
  final stream = <int>[];
  var up = true;
  for (var right = n - 1; right > 0; right -= 2) {
    if (right == 6) right--;
    for (var k = 0; k < n; k++) {
      final r = up ? n - 1 - k : k;
      for (final c in [right, right - 1]) {
        if (!isFunction(v, r, c)) stream.add((m[r][c] != qrMaskBit(mask, r, c)) ? 1 : 0);
      }
    }
    up = !up;
  }
  expect(stream.length >= total * 8, isTrue);
  expect(stream.length - total * 8, lessThan(8));
  final words = [for (var i = 0; i < total; i++) stream.sublist(i * 8, i * 8 + 8).fold(0, (a, b) => a * 2 + b)];
  final blocks = [for (var i = 0; i < n1 + n2; i++) <int>[]];
  var at = 0;
  for (var i = 0; i < (n2 > 0 ? d2 : d1); i++) {
    for (var b = 0; b < blocks.length; b++) {
      if (i < (b < n1 ? d1 : d2)) blocks[b].add(words[at++]);
    }
  }
  final data = [for (final b in blocks) ...b];
  for (var i = 0; i < ecc; i++) {
    for (final b in blocks) {
      b.add(words[at++]);
    }
  }
  for (final b in blocks) {
    var x = 1;
    for (var s = 0; s < ecc; s++) {
      var y = 0;
      for (final w in b) {
        y = gfMultiply(y, x) ^ w;
      }
      expect(y, 0, reason: 'syndrome $s');
      x = gfMultiply(x, 2);
    }
  }
  final all = [for (final w in data) w.toRadixString(2).padLeft(8, '0')].join();
  expect(all.substring(0, 4), '0100', reason: 'byte mode');
  final countBits = v < 10 ? 8 : 16;
  final len = int.parse(all.substring(4, 4 + countBits), radix: 2);
  return utf8.decode([for (var i = 0; i < len; i++) int.parse(all.substring(4 + countBits + i * 8, 12 + countBits + i * 8), radix: 2)]);
}

void main() {
  test('matches another encoder, module for module', () {
    for (final (text, v, mask, rows) in reference) {
      final q = QrCode.encode(text, version: v, mask: mask);
      expect(hexRows(q.modules).join(' '), rows, reason: 'version $v mask $mask');
    }
  });

  test('format and version words match the published values', () {
    expect(qrFormatBits(0).toRadixString(2).padLeft(15, '0'), '101010000010010');
    expect(qrFormatBits(5).toRadixString(2).padLeft(15, '0'), '100000011001110');
    expect(qrVersionBits(7).toRadixString(2).padLeft(18, '0'), '000111110010010100');
  });

  test('every version and mask decodes back', () {
    for (var v = 1; v <= 10; v++) {
      final text = 'é http://10.0.0.1/'.padRight(qrCapacity(v) - 1, 'q').substring(0, qrCapacity(v) - 1);
      for (var mask = 0; mask < 8; mask++) {
        final q = QrCode.encode(text, version: v, mask: mask);
        expect(q.size, v * 4 + 17);
        expect(decode(q.modules), text, reason: 'v$v m$mask');
      }
    }
  });

  test('picks the smallest version and the mask with the lowest penalty', () {
    final q = QrCode.encode('http://192.168.43.1:8080/');
    expect(q.version, 2);
    final scores = [for (var m = 0; m < 8; m++) qrPenalty(QrCode.encode('http://192.168.43.1:8080/', mask: m).modules)];
    expect(scores[q.mask], scores.reduce((a, b) => a < b ? a : b));
    expect(decode(q.modules), 'http://192.168.43.1:8080/');
    expect(QrCode.encode('x' * 213).version, 10);
    expect(() => QrCode.encode('x' * 214), throwsArgumentError);
  });
}
