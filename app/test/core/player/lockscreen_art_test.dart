import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/lockscreen_art.dart';

void main() {
  test('only the newest lock screen pictures stay on the phone', () async {
    final dir = await Directory.systemTemp.createTemp('lockscreen');
    addTearDown(() => dir.delete(recursive: true));
    final start = DateTime(2026);
    for (var i = 0; i < lockscreenArtKept + 5; i++) {
      final f = await File('${dir.path}/$i.png').writeAsString('x');
      await f.setLastModified(start.add(Duration(minutes: i)));
    }
    await trimLockscreenArt(dir);
    expect(dir.listSync(), hasLength(lockscreenArtKept));
    expect(File('${dir.path}/4.png').existsSync(), isFalse);
    expect(File('${dir.path}/5.png').existsSync(), isTrue);
  });
}
