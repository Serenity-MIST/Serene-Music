import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/themes/theme_choice.dart';
import 'package:serene_music/core/themes/theme_link.dart';
import 'package:serene_music/core/themes/theme_package.dart';
import 'package:serene_music/core/themes/theme_shop.dart';

import 'theme_files.dart';

Matcher says(String words) => throwsA(isA<ThemeProblem>().having((e) => e.words, 'words', contains(words)));

void main() {
  late Directory dir;
  late FakeGitHub hub;
  late ThemeShop shop;
  final link = ThemeLink.read('github.com/Me/themes/tree/main/plum');
  const at = 'Me/themes/main/plum';

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('themes');
    hub = FakeGitHub()..put(at, themeJson());
    shop = ThemeShop(Directory('${dir.path}/themes'), fetch: hub.fetch);
  });
  tearDown(() => dir.delete(recursive: true));

  Future<KeptTheme> add() async => shop.add((await shop.look(link)).single);
  List<String> left() => [for (final f in shop.root.listSync()) f.uri.pathSegments.lastWhere((s) => s.isNotEmpty)]..sort();

  test('one theme: every file is fetched and it is there afterwards', () async {
    final parts = <double>[];
    final t = await shop.add((await shop.look(link)).single, progress: parts.add);
    expect(t.key, 'me.plum');
    expect(parts.last, 1);
    for (final f in t.package.files) {
      expect(await t.file(f).exists(), isTrue, reason: f);
    }
    final kept = (await shop.all()).single;
    expect(kept.package.name, 'Plum');
    expect(kept.link!.page, link.page);
    expect(left(), ['me.plum']);
  });

  test('a collection offers each of its themes, less the broken ones', () async {
    hub
      ..put('Me/themes/HEAD/pear', themeJson(id: 'pear'))
      ..put('Me/themes/HEAD/plum', themeJson())
      ..files['Me/themes/HEAD/bad/theme.json'] = '{'
      ..files['Me/themes/HEAD/themes.json'] = jsonEncode({'themes': ['pear', 'bad', 'plum', '../x', 4]});
    final o = await shop.look(ThemeLink.read('Me/themes'));
    expect([for (final x in o) x.package.id], ['pear', 'plum']);
    expect(hub.asked.where((p) => p.contains('..')), isEmpty);
  });

  test('nothing there says so', () async {
    await expectLater(shop.look(ThemeLink.read('Me/nothing')), says('no Serene theme'));
    hub.files['Me/nothing/HEAD/themes.json'] = 'oops';
    await expectLater(shop.look(ThemeLink.read('Me/nothing')), says('no Serene theme'));
  });

  test('a lost connection, a missing or a wrong file leaves nothing behind', () async {
    final offer = (await shop.look(link)).single;
    hub.broken.add('$at/ring.svg');
    await expectLater(shop.add(offer), says('could not reach'));
    hub.broken.clear();
    hub.files.remove('$at/ring.svg');
    await expectLater(shop.add(offer), says('missing a file (ring.svg)'));
    hub.files['$at/ring.svg'] = '<html>not a picture</html>';
    await expectLater(shop.add(offer), says('damaged (ring.svg)'));
    expect(left(), isEmpty);
    expect(await shop.all(), isEmpty);
  });

  test('an update takes the place of the old one, and a failed one leaves it whole', () async {
    final t = await add();
    expect(await shop.newer(t), isNull);
    hub.put(at, themeJson(version: '2.0', more: {'icon': 'new.svg'}));
    final n = (await shop.newer(t))!;
    hub.broken.add('$at/on.svg');
    await expectLater(shop.add(n), says('could not reach'));
    expect((await shop.kept(t.key))!.package.version, '1.0');
    hub.broken.clear();
    await shop.add(n);
    final now = (await shop.kept(t.key))!;
    expect(now.package.version, '2.0');
    expect(await now.file('new.svg').exists(), isTrue);
    expect(left(), ['me.plum']);
  });

  test('closed in the middle of an update: the old one comes back', () async {
    final t = await add();
    await t.folder.rename('${shop.root.path}/.old-${t.key}');
    expect((await shop.all()).single.package.version, '1.0');
    expect(left(), ['me.plum']);
  });

  test('a damaged theme is not listed and does not stop the others', () async {
    await add();
    await Directory('${shop.root.path}/me.bad').create();
    await File('${shop.root.path}/me.bad/theme.json').writeAsString('{');
    expect([for (final t in await shop.all()) t.key], ['me.plum']);
    expect(await shop.kept('../me.plum'), isNull);
    expect(await shop.kept('gone'), isNull);
  });

  test('the choice is saved beside them, and removing takes the folder', () async {
    expect((await shop.chosen()).key, isNull);
    final t = await add();
    await shop.choose(ThemeChoice(key: t.key, off: const {ThemePart.opening}));
    expect((await shop.chosen()).key, 'me.plum');
    expect((await shop.chosen()).off, {ThemePart.opening});
    await shop.remove(t);
    expect(await shop.all(), isEmpty);
  });
}
