/// The key that locks the saved AI keys on a PC: made once, and kept in a file
/// that Windows encrypts for the signed-in Windows user (DPAPI), so a copy of
/// the file is no use on another account or PC.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:path_provider/path_provider.dart';

final class _Blob extends Struct {
  @Uint32()
  external int size;
  external Pointer<Uint8> data;
}

typedef _CryptC = Int32 Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Uint32, Pointer<_Blob>);
typedef _CryptDart = int Function(Pointer<_Blob>, Pointer<Void>, Pointer<Void>, Pointer<Void>, Pointer<Void>, int, Pointer<_Blob>);
typedef _FreeC = Pointer<Void> Function(Pointer<Void>);

/// CRYPTPROTECT_UI_FORBIDDEN: never show a window.
const _noWindow = 0x1;

Uint8List _crypt(String function, Uint8List bytes) {
  final call = DynamicLibrary.open('crypt32.dll').lookupFunction<_CryptC, _CryptDart>(function);
  final free = DynamicLibrary.open('kernel32.dll').lookupFunction<_FreeC, _FreeC>('LocalFree');
  return using((arena) {
    final input = arena<_Blob>();
    final output = arena<_Blob>();
    final data = arena<Uint8>(bytes.length);
    data.asTypedList(bytes.length).setAll(0, bytes);
    input.ref
      ..size = bytes.length
      ..data = data;
    if (call(input, nullptr, nullptr, nullptr, nullptr, _noWindow, output) == 0) {
      throw StateError('Windows could not lock or unlock the key');
    }
    final out = Uint8List.fromList(output.ref.data.asTypedList(output.ref.size));
    free(output.ref.data.cast());
    return out;
  });
}

/// 32 random bytes as base64, the same every time on this Windows account.
/// Null off Windows.
Future<String?> desktopDeviceKey() async {
  if (!Platform.isWindows) return null;
  final dir = await getApplicationSupportDirectory();
  final file = File('${dir.path}${Platform.pathSeparator}device-key.bin');
  if (await file.exists()) {
    return base64Encode(_crypt('CryptUnprotectData', await file.readAsBytes()));
  }
  final random = Random.secure();
  final key = Uint8List.fromList([for (var i = 0; i < 32; i++) random.nextInt(256)]);
  await file.parent.create(recursive: true);
  await file.writeAsBytes(_crypt('CryptProtectData', key), flush: true);
  return base64Encode(key);
}
