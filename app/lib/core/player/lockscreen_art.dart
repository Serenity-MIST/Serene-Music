/// Cover art for the lock screen and media notification: a real local file
/// (768 px wide) made from the cover cache, so it never depends on a remote
/// link that may fail. Optionally blurred (`lockscreen_cover_blur`).
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:path_provider/path_provider.dart';

import '../images/cover_image.dart';

/// Width of the lock-screen copy (the brief asks for 512 to 1024 px).
const lockscreenArtWidth = 768;

/// Pictures kept; older ones go.
const lockscreenArtKept = 100;

/// Keeps the newest [lockscreenArtKept] pictures in [dir].
Future<void> trimLockscreenArt(Directory dir) async {
  try {
    final files = <(DateTime, File)>[];
    await for (final f in dir.list()) {
      if (f is File) files.add(((await f.stat()).modified, f));
    }
    if (files.length <= lockscreenArtKept) return;
    files.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, f) in files.skip(lockscreenArtKept)) {
      await f.delete();
    }
  } catch (_) {
    // Tried again at the next picture.
  }
}

/// The cache file name for one cover and blur choice.
String lockscreenArtName(String url, {required bool blur}) =>
    '${url.hashCode.toUnsigned(32).toRadixString(16)}${blur ? '-blur' : ''}.png';

/// A `file://` Uri of the lock-screen copy of [url], or null when the cover
/// can't be fetched or drawn (the caller then shows no art, or the link).
Future<Uri?> lockscreenArt(String url, {bool blur = false}) async {
  try {
    final dir = Directory(
      '${(await getTemporaryDirectory()).path}${Platform.pathSeparator}lockscreen',
    );
    final out = File(
      '${dir.path}${Platform.pathSeparator}${lockscreenArtName(url, blur: blur)}',
    );
    if (await out.exists() && await out.length() > 0) return out.uri;
    final File source;
    if (url.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(url)) {
      source = File(url);
    } else if (url.startsWith('file:')) {
      source = File.fromUri(Uri.parse(url));
    } else {
      source = await coverCacheManager
          .getSingleFile(url)
          .timeout(const Duration(seconds: 15));
    }
    final codec = await ui.instantiateImageCodec(
      await source.readAsBytes(),
      targetWidth: lockscreenArtWidth,
    );
    final image = (await codec.getNextFrame()).image;
    final w = image.width.toDouble(), h = image.height.toDouble();
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder, ui.Rect.fromLTWH(0, 0, w, h));
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;
    if (blur) {
      paint.imageFilter = ui.ImageFilter.blur(
        sigmaX: 24,
        sigmaY: 24,
        tileMode: ui.TileMode.mirror,
      );
    }
    canvas.drawImage(image, ui.Offset.zero, paint);
    final rendered = await recorder.endRecording().toImage(
      image.width,
      image.height,
    );
    final png = await rendered.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) return null;
    await dir.create(recursive: true);
    await out.writeAsBytes(png.buffer.asUint8List(), flush: true);
    await trimLockscreenArt(dir);
    return out.uri;
  } catch (_) {
    return null;
  }
}
