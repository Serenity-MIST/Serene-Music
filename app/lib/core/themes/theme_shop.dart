/// Fetches themes from GitHub and keeps them with the app. A theme is only put in place
/// once every file has arrived and is what it says it is, so a lost connection never
/// leaves half a theme.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import 'theme_choice.dart';
import 'theme_link.dart';
import 'theme_package.dart';

/// Gets a file, at most [most] bytes; null when there is none.
typedef ThemeFetch = Future<Uint8List?> Function(Uri from, int most);

/// A theme on GitHub that could be added.
class ThemeOffer {
  const ThemeOffer(this.link, this.package, this.text);
  final ThemeLink link;
  final ThemePackage package;

  /// Its theme.json, as it came.
  final String text;
}

/// A theme that is with the app.
class KeptTheme {
  const KeptTheme({required this.key, required this.folder, required this.package, required this.link});

  /// What is saved as the user's choice: whose it is and which.
  final String key;
  final Directory folder;
  final ThemePackage package;
  final ThemeLink? link;

  File file(String path) => File('${folder.path}/$path');
}

class ThemeShop {
  ThemeShop(this.root, {ThemeFetch? fetch}) : _fetch = fetch ?? fetchFile;
  final Directory root;
  final ThemeFetch _fetch;

  static Future<ThemeShop> open() async => ThemeShop(Directory('${(await getApplicationSupportDirectory()).path}/themes'));

  static String keyOf(ThemeLink link, ThemePackage p) => '${link.owner.toLowerCase()}.${p.id}';

  /// The theme at [link], or all of them when it is a collection.
  Future<List<ThemeOffer>> look(ThemeLink link) async {
    final one = await _offer(link);
    if (one != null) return [one];
    final list = await _fetch(link.file('themes.json'), ThemeLimits.json);
    if (list == null) throw const ThemeProblem('There is no Serene theme at that link.');
    Object? names;
    try {
      names = jsonDecode(utf8.decode(list));
    } catch (_) {/* the next line says so */}
    names = names is Map ? names['themes'] : names;
    if (names is! List) throw const ThemeProblem('There is no Serene theme at that link.');
    final offers = await Future.wait([
      for (final n in names.whereType<String>().where((n) => RegExp(r'^[A-Za-z0-9_][A-Za-z0-9_.-]*$').hasMatch(n)).take(40))
        () async {
          try {
            return await _offer(link.inside(n));
          } on ThemeProblem {
            return null;
          }
        }(),
    ]);
    final found = offers.nonNulls.toList();
    if (found.isEmpty) throw const ThemeProblem('There is no Serene theme at that link.');
    return found;
  }

  Future<ThemeOffer?> _offer(ThemeLink link) async {
    final b = await _fetch(link.file('theme.json'), ThemeLimits.json);
    if (b == null) return null;
    final text = utf8.decode(b, allowMalformed: true);
    return ThemeOffer(link, ThemePackage.read(text), text);
  }

  /// Fetches all of [offer] and puts it in place of an older one.
  Future<KeptTheme> add(ThemeOffer offer, {void Function(double part)? progress}) async {
    final p = offer.package, key = keyOf(offer.link, p);
    await root.create(recursive: true);
    final stage = await root.createTemp('.new-');
    try {
      var done = 0, weight = 0;
      final wait = p.files.toList();
      Future<void> one(String path) async {
        final b = await _fetch(offer.link.file(path), path.endsWith('.js') ? ThemeLimits.code : ThemeLimits.file);
        if (b == null) throw ThemeProblem('This theme is missing a file ($path).');
        if (!_isWhatItSays(path, b)) throw ThemeProblem('A file in this theme is damaged ($path).');
        if ((weight += b.length) > ThemeLimits.all) throw const ThemeProblem('This theme is too big.');
        final f = File('${stage.path}/$path');
        await f.parent.create(recursive: true);
        await f.writeAsBytes(b);
        progress?.call(++done / p.files.length);
      }

      Future<void> worker() async {
        try {
          while (wait.isNotEmpty) {
            await one(wait.removeLast());
          }
        } catch (_) {
          wait.clear();
          rethrow;
        }
      }

      await Future.wait([for (var i = 0; i < 6; i++) worker()]);
      await File('${stage.path}/theme.json').writeAsString(offer.text);
      await File('${stage.path}/from.json').writeAsString(jsonEncode(offer.link.toJson()));
      final to = Directory('${root.path}/$key'), old = Directory('${root.path}/.old-$key');
      if (await old.exists()) await old.delete(recursive: true);
      if (await to.exists()) await to.rename(old.path);
      await stage.rename(to.path);
      if (await old.exists()) await old.delete(recursive: true);
      return KeptTheme(key: key, folder: to, package: p, link: offer.link);
    } catch (_) {
      if (await stage.exists()) await stage.delete(recursive: true).then((_) {}, onError: (Object _) {});
      rethrow;
    }
  }

  Future<KeptTheme?> kept(String key) async {
    if (!RegExp(r'^[a-z0-9_][a-z0-9_.-]*$').hasMatch(key) || key.contains('..')) return null;
    final d = Directory('${root.path}/$key');
    // Closed in the middle of an update: the one before is still whole.
    final old = Directory('${root.path}/.old-$key');
    try {
      if (!await d.exists() && await old.exists()) await old.rename(d.path);
      final p = ThemePackage.read(await File('${d.path}/theme.json').readAsString());
      Object? from;
      try {
        from = jsonDecode(await File('${d.path}/from.json').readAsString());
      } catch (_) {/* it still works, it just cannot be updated */}
      return KeptTheme(key: key, folder: d, package: p, link: ThemeLink.fromJson(from));
    } on FileSystemException {
      return null;
    } on ThemeProblem {
      return null;
    }
  }

  Future<List<KeptTheme>> all() async {
    if (!await root.exists()) return const [];
    final keys = <String>{
      await for (final d in root.list())
        if (d is Directory) d.uri.pathSegments.lastWhere((s) => s.isNotEmpty).replaceFirst(RegExp(r'^\.old-'), ''),
    };
    final found = (await Future.wait(keys.where((k) => !k.startsWith('.')).map(kept))).nonNulls.toList();
    return found..sort((a, b) => a.package.name.toLowerCase().compareTo(b.package.name.toLowerCase()));
  }

  /// The newer version on GitHub; null when [theme] is up to date.
  Future<ThemeOffer?> newer(KeptTheme theme) async {
    final link = theme.link;
    if (link == null) return null;
    final o = await _offer(link);
    return o == null || o.package.id != theme.package.id || o.package.version == theme.package.version ? null : o;
  }

  /// What the user chose. It is kept beside the themes, not in the core's store, because
  /// the opening animation needs it before the core is up.
  File get _choice => File('${root.path}/now.json');
  Future<ThemeChoice> chosen() async {
    try {
      return ThemeChoice.read(await _choice.readAsString());
    } on FileSystemException {
      return const ThemeChoice();
    }
  }

  Future<void> choose(ThemeChoice c) async {
    await root.create(recursive: true);
    final next = File('${root.path}/now.json.new');
    await next.writeAsString(c.toJson(), flush: true);
    await next.rename(_choice.path);
  }

  Future<void> remove(KeptTheme theme) => theme.folder.delete(recursive: true);

  static bool _isText(Uint8List b) {
    try {
      return !b.contains(0) && utf8.decode(b).trim().isNotEmpty;
    } on FormatException {
      return false;
    }
  }

  static bool _isWhatItSays(String path, Uint8List b) {
    bool at(int i, String s) => b.length >= i + s.length && String.fromCharCodes(b, i, i + s.length) == s;
    return switch (path.split('.').last) {
      'js' => _isText(b),
      'webp' => at(0, 'RIFF') && at(8, 'WEBP'),
      'png' => b.length > 8 && b[0] == 0x89 && at(1, 'PNG'),
      'jpg' || 'jpeg' => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8,
      'ttf' || 'otf' => at(0, 'OTTO') || at(0, 'true') || b.length > 4 && b[0] == 0 && b[1] == 1 && b[2] == 0 && b[3] == 0,
      _ => String.fromCharCodes(b, 0, b.length < 2000 ? b.length : 2000).contains('<svg'),
    };
  }
}

/// Over https, only from the address asked for, and never more than [most].
Future<Uint8List?> fetchFile(Uri from, int most) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final r = await client.getUrl(from).then((q) => (q..followRedirects = false).close()).timeout(const Duration(seconds: 20));
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw ThemeProblem('GitHub did not send the theme (${r.statusCode}). Try again in a while.');
    final out = BytesBuilder(copy: false);
    await for (final part in r.timeout(const Duration(seconds: 20))) {
      out.add(part);
      if (out.length > most) throw const ThemeProblem('This theme is too big.');
    }
    return out.takeBytes();
  } on IOException {
    throw const ThemeProblem('Serene could not reach GitHub. Check your internet and try again.');
  } on TimeoutException {
    throw const ThemeProblem('GitHub took too long to answer. Try again in a while.');
  } finally {
    client.close(force: true);
  }
}
