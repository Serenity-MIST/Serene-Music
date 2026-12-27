// A small theme, made up, for the tests.
import 'dart:convert';
import 'dart:typed_data';

import 'package:serene_music/core/themes/theme_package.dart';

const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"><rect width="10" height="10" fill="#f00"/></svg>';

Map<String, Object?> themeJson({String id = 'plum', String version = '1.0', Map<String, Object?> more = const {}}) => {
  'format': 1,
  'id': id,
  'name': 'Plum',
  'author': 'Someone',
  'version': version,
  'icon': 'mark.svg',
  'art': {'mark': 'mark.svg'},
  'sprites': {'petal': 'fx/petal.svg'},
  'effects': {
    'tap': {
      'layers': [
        {'type': 'burst', 'sprite': ['petal'], 'count': 6, 'life': 0.5},
      ],
    },
    'like': {
      'layers': [
        {'type': 'stamp', 'sprite': 'petal', 'life': 0.6},
      ],
    },
  },
  'modes': {
    'dark': {
      'name': 'Night',
      'vars': {'bg': '#100808', 'panel': '#180c0c', 'card': '#201010', 'card2': '#2a1616', 'wash': '#301414', 'bar': '#180c0c', 'ink': '#fff4ee', 'ink2': '#d8c0b8', 'ink3': '#b09a92', 'on': '#ff6a4a', 'onink': '#1a0804', 'hot': '#ff8a6a'},
      'art': {'ring': 'ring.svg', 'heartOn': 'on.svg'},
    },
    'light': {
      'name': 'Snow',
      'vars': {'bg': '#f4f4f8', 'panel': '#ffffff', 'card': '#ffffff', 'card2': '#eeeef4', 'wash': '#e8e8f0', 'bar': '#ffffff', 'ink': '#241414', 'ink2': '#5a4444', 'ink3': '#746060', 'on': '#a82428', 'onink': '#ffffff', 'hot': '#a82428'},
      'art': {'ring': 'ring.svg', 'heartOn': 'on.svg'},
    },
  },
  ...more,
};

ThemePackage packageOf(Map<String, Object?> json) => ThemePackage.read(jsonEncode(json));

/// GitHub, made up: what is at each address.
class FakeGitHub {
  final Map<String, Object> files = {};
  final List<String> asked = [];

  /// Paths that never arrive.
  final Set<String> broken = {};

  void put(String folder, Map<String, Object?> json) {
    files['$folder/theme.json'] = jsonEncode(json);
    for (final f in packageOf(json).files) {
      files['$folder/$f'] = svg;
    }
  }

  Future<Uint8List?> fetch(Uri from, int most) async {
    final path = from.pathSegments.join('/');
    asked.add(path);
    if (broken.contains(path)) throw const ThemeProblem('Serene could not reach GitHub. Check your internet and try again.');
    final v = files[path];
    return switch (v) {
      final String s => Uint8List.fromList(utf8.encode(s)),
      final Uint8List b => b,
      _ => null,
    };
  }
}
