// The icon file for Windows: each size is found where its entry says.
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/pc_app_icon.dart';

void main() {
  test('every size is listed and points at its own picture', () {
    final big = Uint8List.fromList(List.filled(300, 1)), small = Uint8List.fromList(List.filled(40, 2));
    final ico = icoOf([(256, big), (16, small)]), d = ByteData.sublistView(ico);
    expect([d.getUint16(0, Endian.little), d.getUint16(2, Endian.little), d.getUint16(4, Endian.little)], [0, 1, 2]);
    expect(ico[6], 0, reason: '0 stands for 256');
    expect(ico[22], 16);
    for (final (n, want) in [(0, big), (1, small)]) {
      final size = d.getUint32(6 + 16 * n + 8, Endian.little), at = d.getUint32(6 + 16 * n + 12, Endian.little);
      expect(ico.sublist(at, at + size), want);
    }
    expect(ico.length, 38 + 340);
  });
}
