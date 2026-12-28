/// Serene's picture on a PC: on the taskbar, the desktop and the Start menu. It is one of
/// the app icons, or the one a theme brings. Windows wants a file with every size in it,
/// so that is made here.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../../diagnostics/app_log.dart';
import '../bridge/bridge.dart' as api;
import '../device/app_icons.dart' show appIconChoices;
import '../themes/theme_now.dart' show ThemeNow, readPicture;
import '../themes/theme_shop.dart' show KeptTheme;

abstract final class PcAppIcon {
  static const _key = 'pc_app_icon', _own = 'serene';
  /// The file with the picture that is on; empty for Serene's own. The tray shows it too.
  static final shown = ValueNotifier<String>('');
  static const _device = MethodChannel('music.serene/device');
  static const _sizes = [256, 64, 48, 40, 32, 24, 20, 16];

  /// The app icon made for [t], if there is one.
  static String? madeFor(KeptTheme t) {
    final id = t.package.id.replaceAll('-', '');
    return appIconChoices.any((c) => c.id == id) ? id : null;
  }

  static String _of(KeptTheme? t) => t == null ? _own : madeFor(t) ?? (t.package.icon == null ? _own : 'theme');

  static Future<String?> _saved() async => switch (jsonDecode(await api.getDeviceSetting(key: _key) ?? 'null')) {
    final String s => s,
    _ => null,
  };

  static Future<String> current() async => await _saved() ?? _of(ThemeNow.instance.theme.value);

  static Future<void> choose(String id) async {
    await _put(id);
    await api.setDeviceSetting(key: _key, valueJson: jsonEncode(id));
  }

  /// Another theme was put on, or none: its picture comes with it.
  static Future<void> wear(KeptTheme? t) => _quietly(() => choose(_of(t)));

  /// Each start: Windows forgets the window's picture, and an update makes the shortcuts new.
  static Future<void> begin() => _quietly(() async {
    final id = await current();
    if (id != _own) await _put(id);
  });

  static Future<void> _quietly(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      AppLog.line('settings', 'app icon: not changed (${e.runtimeType})');
    }
  }

  static Future<void> _put(String id) async {
    final file = id == _own ? '' : (await _file(id)).path, n = await _device.invokeMethod<int>('setAppIcon', file) ?? 0;
    AppLog.line('settings', 'app icon: $id, ${n < 0 ? 'Windows could not read it' : '$n shortcuts changed'}');
    if (n < 0) throw StateError('icon');
    shown.value = file;
  }

  static Future<File> _file(String id) async {
    final t = ThemeNow.instance.theme.value, themed = id == 'theme' && t != null;
    if (id == 'theme' && t?.package.icon == null) throw StateError('no theme');
    final dir = await Directory('${(await getApplicationSupportDirectory()).path}${Platform.pathSeparator}icons').create(recursive: true);
    // Windows remembers a picture by its file's name.
    final name = themed ? '${t.key}-${t.package.version}'.replaceAll(RegExp('[^A-Za-z0-9.-]'), '_') : '$id-1';
    final file = File('${dir.path}${Platform.pathSeparator}$name.ico');
    if (await file.exists()) return file;
    final ui.Image picture;
    if (themed) {
      picture = await readPicture(t.file(t.package.icon!), most: 256);
    } else {
      final codec = await ui.instantiateImageCodec(Uint8List.sublistView(await rootBundle.load('assets/app-icons/$id.png')));
      picture = (await codec.getNextFrame()).image;
      codec.dispose();
    }
    final sizes = <(int, Uint8List)>[for (final s in _sizes) (s, await _at(picture, s, round: !themed))];
    picture.dispose();
    await file.writeAsBytes(icoOf(sizes), flush: true);
    return file;
  }

  static Future<Uint8List> _at(ui.Image i, int size, {required bool round}) async {
    final rec = ui.PictureRecorder(), c = ui.Canvas(rec), all = ui.Rect.fromLTWH(0, 0, size * 1.0, size * 1.0);
    if (round) c.clipRRect(ui.RRect.fromRectAndRadius(all, ui.Radius.circular(size * 0.22)));
    final k = size / (i.width > i.height ? i.width : i.height);
    c.drawImageRect(i, ui.Rect.fromLTWH(0, 0, i.width * 1.0, i.height * 1.0), ui.Rect.fromCenter(center: all.center, width: i.width * k, height: i.height * k), ui.Paint()..filterQuality = ui.FilterQuality.medium);
    final p = rec.endRecording(), made = await p.toImage(size, size);
    p.dispose();
    final png = (await made.toByteData(format: ui.ImageByteFormat.png))!;
    made.dispose();
    return Uint8List.sublistView(png);
  }
}

/// An .ico file of PNG pictures, each with its size in pixels.
Uint8List icoOf(List<(int, Uint8List)> pictures) {
  final head = ByteData(6 + 16 * pictures.length)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, pictures.length, Endian.little);
  var at = head.lengthInBytes;
  for (final (n, (size, png)) in pictures.indexed) {
    final e = 6 + 16 * n;
    head
      ..setUint8(e, size >= 256 ? 0 : size)
      ..setUint8(e + 1, size >= 256 ? 0 : size)
      ..setUint16(e + 4, 1, Endian.little)
      ..setUint16(e + 6, 32, Endian.little)
      ..setUint32(e + 8, png.length, Endian.little)
      ..setUint32(e + 12, at, Endian.little);
    at += png.length;
  }
  return (BytesBuilder()
        ..add(Uint8List.sublistView(head))
        ..addAll(pictures))
      .toBytes();
}

extension on BytesBuilder {
  void addAll(List<(int, Uint8List)> all) {
    for (final (_, png) in all) {
      add(png);
    }
  }
}
