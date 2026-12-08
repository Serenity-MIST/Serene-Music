/// Makes sure a picked photo reaches Core as a real file path. Android's
/// picker can hand back a content:// address or a cache file that is gone;
/// Core only reads plain paths, so those are copied to a temp file first.
library;

import 'dart:io';
import 'dart:typed_data';

/// A plain, existing file path for a picked photo. [path] is what the picker
/// gave; [readBytes] reads the photo itself (XFile.readAsBytes); [tempDir] is
/// where a copy goes when [path] can't be read as a file.
Future<String> plainPickedPath({
  required String path,
  required Future<Uint8List> Function() readBytes,
  required Future<Directory> Function() tempDir,
}) async {
  var plain = path;
  if (plain.startsWith('file://')) plain = Uri.parse(plain).toFilePath();
  final readable = !plain.contains('://') && await File(plain).exists();
  if (readable) return plain;
  final dir = await tempDir();
  await dir.create(recursive: true);
  final dot = path.lastIndexOf('.');
  final slash = path.lastIndexOf('/');
  final ext = dot > slash && path.length - dot <= 6 ? path.substring(dot) : '.jpg';
  final file = File('${dir.path}${Platform.pathSeparator}picked-${DateTime.now().microsecondsSinceEpoch}$ext');
  await file.writeAsBytes(await readBytes(), flush: true);
  return file.path;
}

/// What Core is given: web addresses and cover:// names as they are, a
/// file:// address as a plain path, anything else untouched.
String? coverForCore(String? v) => v != null && v.startsWith('file://') ? Uri.parse(v).toFilePath() : v;
