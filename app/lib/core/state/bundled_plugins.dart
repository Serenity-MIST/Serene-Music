/// Installs the free song-info plugins that ship inside the app
/// (`assets/plugins/`, listed in `bundled.json`) so a fresh install can
/// search straight away. No audio source is bundled: people add their own.
///
/// Rules:
/// - A bundled plugin is installed the first time this device sees it.
/// - If you remove it, it stays removed (we remember what we've offered).
/// - If a newer app carries a newer version and the plugin is still the
///   bundled copy (not installed from a repo), it is updated.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../bridge/bridge.dart' as api;

const _seenKey = 'sources.bundled_seen';
const _assetRoot = 'assets/plugins';
const _files = ['manifest.json', 'plugin.js'];

class BundledPlugin {
  const BundledPlugin(this.id, this.version, this.dir);
  final String id;
  final String version;
  final String dir;
}

/// What to do with one bundled plugin. Pure, so it can be unit tested.
enum BundledAction { install, update, skip }

BundledAction decideBundled({
  required BundledPlugin bundled,
  required String? seenVersion,
  required String? installedVersion,
  required bool installedFromRepo,
}) {
  if (seenVersion == null) {
    // Never offered on this device.
    if (installedVersion == null) return BundledAction.install;
    if (!installedFromRepo &&
        compareVersions(bundled.version, installedVersion) > 0) {
      return BundledAction.update;
    }
    return BundledAction.skip;
  }
  // Offered before: removed means the user removed it.
  if (installedVersion == null || installedFromRepo) return BundledAction.skip;
  return compareVersions(bundled.version, installedVersion) > 0
      ? BundledAction.update
      : BundledAction.skip;
}

/// Compares dotted numeric versions ("0.1.10" > "0.1.9"). Anything after
/// a '-' or '+' is ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp('[-+]'))
      .first
      .split('.')
      .map((p) => int.tryParse(p) ?? 0)
      .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

Future<List<BundledPlugin>> _readBundled() async {
  final raw = await rootBundle.loadString('$_assetRoot/bundled.json');
  final list = (jsonDecode(raw) as Map<String, dynamic>)['plugins'] as List;
  return [
    for (final p in list.cast<Map<String, dynamic>>())
      BundledPlugin(p['id'] as String, p['version'] as String, p['dir'] as String),
  ];
}

Future<Map<String, String>> _readSeen() async {
  final raw = await api.getDeviceSetting(key: _seenKey);
  if (raw == null || raw.isEmpty) return {};
  try {
    return (jsonDecode(raw) as Map<String, dynamic>).cast<String, String>();
  } catch (_) {
    return {};
  }
}

Future<String> _copyToDisk(BundledPlugin p) async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory('${support.path}/bundled-plugins/${p.dir}');
  await dir.create(recursive: true);
  for (final f in _files) {
    final data = await rootBundle.load('$_assetRoot/${p.dir}/$f');
    await File('${dir.path}/$f').writeAsBytes(data.buffer.asUint8List());
  }
  return dir.path;
}

/// Run once per app start, after the core has started. Never throws.
Future<void> installBundledPlugins() async {
  try {
    final bundled = await _readBundled();
    final seen = await _readSeen();
    final installed = {for (final p in await api.installedPlugins()) p.id: p};
    var changed = false;
    for (final b in bundled) {
      final have = installed[b.id];
      final action = decideBundled(
        bundled: b,
        seenVersion: seen[b.id],
        installedVersion: have?.version,
        installedFromRepo: have?.repoUrl != null,
      );
      if (action != BundledAction.skip) {
        try {
          await api.installPluginFromFolder(path: await _copyToDisk(b));
          debugPrint('bundled plugins: ${action.name} ${b.id} ${b.version}');
        } catch (e) {
          debugPrint('bundled plugins: ${b.id} failed: $e');
          continue; // try again next start
        }
      }
      if (seen[b.id] != b.version) {
        seen[b.id] = b.version;
        changed = true;
      }
    }
    if (changed) {
      await api.setDeviceSetting(key: _seenKey, valueJson: jsonEncode(seen));
    }
  } catch (e, st) {
    debugPrint('bundled plugins failed: $e\n$st');
  }
}
