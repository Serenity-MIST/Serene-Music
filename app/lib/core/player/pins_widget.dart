/// Writes `pins_widget.json` into the app's files folder so the Android pins
/// widget can read the pinned items without starting Flutter.
///
/// Call [writePinsWidgetJson] whenever the pins (the `home_pins` setting) or
/// their titles change. The file looks like:
/// `{"version":1,"count":2,"pins":[{"kind":"playlist","id":"..","title":".."}]}`
/// `kind` is `playlist`, `album`, `artist` or `mix`; `subtitle` is optional.
/// `art` is the local file path of the cover when it is already cached, else
/// null (nothing is downloaded for the widget).
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

import '../images/cover_image.dart';

/// One pinned item as the widget shows it.
class PinWidgetItem {
  const PinWidgetItem({
    required this.kind,
    required this.id,
    required this.title,
    this.subtitle,
    this.artUrl,
    this.art,
  });

  final String kind;
  final String id;
  final String title;
  final String? subtitle;

  /// The cover's link (or local path); [writePinsWidgetJson] looks it up in
  /// the cover cache to fill [art].
  final String? artUrl;

  /// Local file path of the cover, if known.
  final String? art;

  PinWidgetItem withArt(String? path) => PinWidgetItem(
    kind: kind,
    id: id,
    title: title,
    subtitle: subtitle,
    artUrl: artUrl,
    art: path,
  );

  Map<String, Object?> toJson() => {
    'kind': kind,
    'id': id,
    'title': title,
    if (subtitle != null && subtitle!.isNotEmpty) 'subtitle': subtitle,
    'art': art,
  };
}

/// The file's text for [pins] (a stable, testable function).
String pinsWidgetJson(List<PinWidgetItem> pins) => jsonEncode({
  'version': 1,
  'count': pins.length,
  'pins': [for (final p in pins) p.toJson()],
});

/// The cached cover file for [url], or null. Never downloads.
Future<String?> cachedCoverPath(String? url, {BaseCacheManager? cache}) async {
  if (url == null || url.isEmpty) return null;
  try {
    final local = url.startsWith('/') || RegExp(r'^[A-Za-z]:[\\/]').hasMatch(url);
    if (local) return await File(url).exists() ? url : null;
    final hit = await (cache ?? coverCacheManager).getFileFromCache(url);
    final file = hit?.file;
    return file != null && await file.exists() ? file.path : null;
  } catch (_) {
    return null;
  }
}

/// Saves the file (in [dir], or the app's files folder). Never throws: a
/// failure only means the widget keeps its last list.
Future<File?> writePinsWidgetJson(
  List<PinWidgetItem> pins, {
  Directory? dir,
  BaseCacheManager? cache,
}) async {
  try {
    final resolved = [
      for (final p in pins)
        p.art != null ? p : p.withArt(await cachedCoverPath(p.artUrl, cache: cache)),
    ];
    final folder = dir ?? await getApplicationSupportDirectory();
    final file = File('${folder.path}${Platform.pathSeparator}pins_widget.json');
    await file.writeAsString(pinsWidgetJson(resolved), flush: true);
    return file;
  } catch (_) {
    return null;
  }
}
