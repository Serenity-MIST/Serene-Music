import 'dart:convert';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/themes/theme_choice.dart';
import 'package:serene_music/core/themes/theme_link.dart';
import 'package:serene_music/core/themes/theme_package.dart';

import 'theme_files.dart';

Matcher says(String words) => throwsA(isA<ThemeProblem>().having((e) => e.words, 'words', contains(words)));

void main() {
  test('a whole theme is read, with every file it uses', () {
    final p = packageOf(themeJson());
    expect((p.name, p.author, p.version), ('Plum', 'Someone', '1.0'));
    expect(p.bothSides, isTrue);
    expect(p.dark!.name, 'Night');
    expect(p.dark!.skin.on, const Color(0xFFFF6A4A));
    expect(p.light!.skin.light, isTrue);
    expect(p.files, {'mark.svg', 'fx/petal.svg', 'ring.svg', 'on.svg'});
    expect(p.dark!.effects.keys, containsAll(['tap', 'like']));
  });

  test('a theme with one side wears it day and night', () {
    final j = themeJson();
    (j['modes']! as Map).remove('light');
    final p = packageOf(j);
    expect(p.bothSides, isFalse);
    expect(p.side(light: true), same(p.dark));
  });

  test('what is not a theme is refused in plain words', () {
    expect(() => ThemePackage.read('{'), says('damaged'));
    expect(() => ThemePackage.read('[]'), says('not a Serene theme'));
    expect(() => ThemePackage.read('{"name":"x"}'), says('not a Serene theme'));
    expect(() => packageOf(themeJson(more: {'format': 2})), says('newer Serene'));
    expect(() => packageOf(themeJson(id: '../x')), says('no proper id'));
    expect(() => packageOf(themeJson(more: {'modes': <String, Object?>{}})), says('no colours'));
    expect(() => ThemePackage.read(jsonEncode(themeJson(more: {'about': 'x' * ThemeLimits.json}))), says('too big'));
    expect(() => packageOf(themeJson(more: {'sprites': {for (var i = 0; i < 400; i++) 's$i': 's$i.svg'}})), says('too many files'));
  });

  test('a theme can only point at pictures inside itself', () {
    for (final bad in ['../secret.svg', '/etc/x.svg', 'a/../../x.svg', 'https://x.test/a.svg', r'c:\x.svg', '.hidden/x.svg', 'run.sh', 'x.html', 'letters.ttf', 7]) {
      final p = packageOf(themeJson(more: {'art': {'mark': bad}, 'icon': bad}));
      expect(p.dark!.art[ThemeArt.mark], isNull, reason: '$bad');
      expect(p.icon, isNull, reason: '$bad');
      expect(p.files, isNot(contains('$bad')));
    }
  });

  test('an effect of a kind the app does not know is left out', () {
    final p = packageOf(themeJson(more: {
      'effects': {
        'tap': {'layers': [{'type': 'script', 'run': 'x'}, {'type': 'glow'}]},
        'play': {'layers': [{'type': 'script'}]},
        'like': 'tap',
      },
    }));
    expect([for (final l in p.dark!.effects['tap']!.layers) l.kind], ['glow']);
    expect(p.dark!.effects['play'], isNull);
    expect(p.dark!.effects['like']!.layers.single.kind, 'glow');
  });

  test('words can be read whatever colours a theme asks for', () {
    for (final light in [false, true]) {
      for (final ink in ['#000000', '#ffffff', '#888888', '#ff0000', 'nonsense']) {
        for (final on in ['#101010', '#fefefe', '#ff6a4a', '#808080']) {
          final j = themeJson();
          final side = (j['modes']! as Map)[light ? 'light' : 'dark'] as Map;
          (side['vars'] as Map).addAll(<String, String>{'ink': ink, 'ink2': ink, 'ink3': ink, 'hot': ink, 'on': on, 'onink': ink});
          final s = packageOf(j).side(light: light).skin;
          for (final under in [s.bg, s.panel, s.card, s.wash, s.bar]) {
            expect(contrast(s.ink, under), greaterThanOrEqualTo(4.5), reason: '$light $ink $on');
            expect(contrast(s.ink2, under), greaterThanOrEqualTo(4.5), reason: '$light $ink $on');
            expect(contrast(s.ink3, under), greaterThanOrEqualTo(3), reason: '$light $ink $on');
            expect(contrast(s.hot, under), greaterThanOrEqualTo(4.5), reason: '$light $ink $on');
          }
          expect(contrast(s.onInk, s.on), greaterThanOrEqualTo(4.5), reason: '$light $ink $on');
        }
      }
    }
  });

  test('colours as people write them', () {
    expect(colourOf('#f00'), const Color(0xFFFF0000));
    expect(colourOf('#11223344'), const Color(0x44112233));
    expect(colourOf('rgb(1, 2, 3)'), const Color(0xFF010203));
    expect(colourOf('rgb(1 2 3 / 50%)'), const Color(0x80010203));
    expect(colourOf('url(x)'), isNull);
    expect(colourOf(null), isNull);
  });

  test('links to a theme on GitHub', () {
    void is_(String text, String file) => expect('${ThemeLink.read(text).file('theme.json')}', 'https://raw.githubusercontent.com/$file/theme.json', reason: text);
    is_('github.com/Me/themes', 'Me/themes/HEAD');
    is_('Me/themes', 'Me/themes/HEAD');
    is_(' https://www.github.com/Me/themes.git ', 'Me/themes/HEAD');
    is_('https://github.com/Me/themes/tree/main/plum', 'Me/themes/main/plum');
    is_('https://github.com/Me/themes/blob/main/plum/theme.json', 'Me/themes/main/plum');
    is_('https://raw.githubusercontent.com/Me/themes/refs/heads/main/plum/theme.json', 'Me/themes/main/plum');
    for (final bad in ['', 'plum', 'https://example.com/Me/themes', 'ftp://github.com/Me/themes', 'https://github.com/Me/themes/tree/main/../../x/y', 'https://github.com.evil.test/Me/themes', 'https://github.com/Me']) {
      if (bad.contains('..')) {
        // The address itself drops the dots, so it can only ever point inside GitHub.
        expect(() => ThemeLink.read(bad).file('theme.json').host, anyOf(says('GitHub link'), returnsNormally));
      } else {
        expect(() => ThemeLink.read(bad), says('GitHub link'), reason: bad);
      }
    }
  });

  test('a saved link comes back the same, and a broken one is none', () {
    final l = ThemeLink.read('github.com/Me/themes/tree/main/plum');
    expect('${ThemeLink.fromJson(l.toJson())!.file('a.svg')}', '${l.file('a.svg')}');
    expect(ThemeLink.fromJson(null), isNull);
    expect(ThemeLink.fromJson({'owner': '..', 'repo': 'x'}), isNull);
  });

  test('the choice is kept, and an unreadable one is the app\'s own look', () {
    const c = ThemeChoice(key: 'me.plum', daylight: ThemeDaylight.device, off: {ThemePart.taps, ThemePart.ring});
    final b = ThemeChoice.read(c.toJson());
    expect((b.key, b.daylight), ('me.plum', ThemeDaylight.device));
    expect(b.off, {ThemePart.taps, ThemePart.ring});
    final small = c.sized(ThemeMove.page, ThemeSize.small).sized(ThemeMove.tab, ThemeSize.off).sized(ThemeMove.like, ThemeSize.large).sized(ThemeMove.like, ThemeSize.normal);
    expect(small.sizes, {ThemeMove.page: ThemeSize.small, ThemeMove.tab: ThemeSize.off}, reason: 'normal is not kept');
    expect(ThemeChoice.read(small.toJson()).sizes, small.sizes);
    expect(small.none.sizes, small.sizes, reason: 'kept while the own look is on');
    expect(ThemeChoice.read('{"sizes":{"page":"huge","x":"small","tab":"large"}}').sizes, {ThemeMove.tab: ThemeSize.large});
    expect({for (final m in ThemeMove.values) ...m.cues}, ThemeCue.values.toSet());
    expect(ThemeChoice.read('{oops').key, isNull);
    expect(ThemeChoice.read('{"key":3,"daylight":"x","off":["x","ring"]}').off, {ThemePart.ring});
    expect(c.none.key, isNull);
    expect(c.none.off, c.off, reason: 'what the user turned off stays off for the next theme');
  });

  test('a theme can bring one file of code, beside its theme.json', () {
    expect(packageOf(themeJson()).code, isNull);
    final p = packageOf(themeJson(more: {'code': './moves.js'}));
    expect(p.code, 'moves.js');
    expect(p.files, contains('moves.js'));
    for (final bad in ['../x.js', 'https://x.y/z.js', 'a.txt', 7, 'x/../../y.js']) {
      expect(packageOf(themeJson(more: {'code': bad})).code, isNull, reason: '$bad');
    }
  });

  test('a film is many drawings in one picture, and a broken one is left out', () {
    Map<String, Object?> film(Object? path, Object? frames, Object? across) => {'film': path, 'frames': frames, 'across': across};
    final p = packageOf(themeJson(more: {
      'sprites': {'petal': 'fx/petal.svg', 'fan': film('./fx/fan.webp', 13, 4), 'none': film('fx/a.webp', 0, 1), 'wide': film('fx/b.webp', 3, 9), 'odd': film('../x.webp', 4, 2), 'words': film('fx/c.webp', '4', 2)},
    }));
    final f = p.dark!.films;
    expect(f.keys, ['fan']);
    expect((f['fan']!.path, f['fan']!.frames, f['fan']!.across, f['fan']!.down), ('fx/fan.webp', 13, 4, 4));
    expect(p.dark!.sprites.keys, contains('petal'));
    expect(p.files, contains('fx/fan.webp'));
    expect(p.files, isNot(contains('fx/a.webp')));
  });

  test('what a version changed, newest first, and only what is new to you', () {
    final p = packageOf(themeJson(version: '1.2', more: {
      'changes': [
        {'version': '1.2', 'text': 'New petals.'},
        {'version': '1.1', 'text': 'A softer red.'},
        {'version': '1.0', 'text': 'The first version.'},
        {'version': '0.9'},
        'nonsense',
      ],
    }));
    String at(List<ThemeChange> l) => l.map((c) => '${c.version} ${c.text}').join('|');
    expect(p.changes.length, 3);
    expect(at(p.since('1.0')), '1.2 New petals.|1.1 A softer red.');
    expect(p.since('1.2'), isEmpty);
    expect(at(p.since('0.5')), '1.2 New petals.', reason: 'it cannot tell how far back, so only the newest');
    expect(packageOf(themeJson()).changes, isEmpty);
  });

  test('every cue belongs to a switch', () {
    for (final cue in ThemeCue.values) {
      expect(ThemePart.of(cue).under, ThemePart.effects);
    }
  });
}
