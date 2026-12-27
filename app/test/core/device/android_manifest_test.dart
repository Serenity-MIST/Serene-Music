// The app icon is a set of launcher entries (AppIcon.kt). These keep an update from taking
// anyone's home-screen icon away, and the sign-in link on the real screen.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/device/app_icons.dart';

const _main = 'android/app/src/main';

void main() {
  final xml = File('$_main/AndroidManifest.xml').readAsStringSync().replaceAll(RegExp(r'<!--[\s\S]*?-->'), '');
  List<String> blocks(String tag) => [for (final m in RegExp('<$tag\\s[\\s\\S]*?</$tag>').allMatches(xml)) m[0]!];
  String? attr(String block, String name) => RegExp('android:$name="([^"]*)"').firstMatch(block.substring(0, block.indexOf('>')))?[1];
  bool launcher(String b) => b.contains('android.intent.category.LAUNCHER');
  final aliases = blocks('activity-alias');

  test('exactly one launcher entry is on after an install: .MainActivity with the usual icon', () {
    final on = [for (final a in aliases) if (launcher(a) && attr(a, 'enabled') != 'false') a];
    expect(on.map((a) => attr(a, 'name')), ['.MainActivity']);
    expect(attr(on.single, 'icon'), '@mipmap/ic_launcher');
    expect('android.intent.category.LAUNCHER'.allMatches(xml).length, aliases.length, reason: 'only the aliases are launcher entries');
  });

  test('the real screen has no launcher entry and keeps the sign-in link and its settings', () {
    final screen = blocks('activity').single;
    expect(attr(screen, 'name'), '.SereneActivity');
    expect(launcher(screen), isFalse);
    expect(screen, contains('<data android:scheme="serene" android:host="auth"/>'));
    expect(attr(screen, 'launchMode'), 'singleTop');
    expect(attr(screen, 'taskAffinity'), '');
    expect(attr(screen, 'theme'), '@style/LaunchTheme');
    expect(screen, contains('io.flutter.embedding.android.NormalTheme'));
  });

  test('every icon in Settings has its entry, its pictures and its line in AppIcon.kt', () {
    final kotlin = File('$_main/kotlin/music/serene/serene_music/AppIcon.kt').readAsStringSync().replaceFirst('DEFAULT to', '"serene" to');
    final names = {for (final m in RegExp(r'"(\w+)" to "(\w+)"').allMatches(kotlin)) m[1]!: m[2]!};
    expect(names.keys, appIconChoices.map((c) => c.id));
    expect(names.values.map((n) => '.$n'), aliases.map((a) => attr(a, 'name')));
    for (final a in aliases) {
      expect(attr(a, 'targetActivity'), '.SereneActivity');
      expect(attr(a, 'exported'), 'true');
      final icon = attr(a, 'icon')!.split('/').last;
      expect(File('$_main/res/mipmap-anydpi-v26/$icon.xml').existsSync(), isTrue, reason: icon);
      for (final d in ['mdpi', 'hdpi', 'xhdpi', 'xxhdpi', 'xxxhdpi']) {
        expect(File('$_main/res/mipmap-$d/$icon.png').existsSync(), isTrue, reason: '$icon $d');
      }
    }
    for (final c in appIconChoices) {
      expect(File(c.asset).existsSync(), isTrue, reason: c.asset);
    }
  });

  test('nothing in the Android code opens the launcher entry instead of the screen', () {
    for (final f in Directory('$_main/kotlin').listSync(recursive: true).whereType<File>()) {
      final code = f.readAsStringSync();
      expect(code, isNot(contains('getLaunchIntentForPackage')), reason: f.path);
      expect(code, isNot(contains('MainActivity::class')), reason: f.path);
    }
  });
}
