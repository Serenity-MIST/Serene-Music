
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/images/cover_image.dart';
import 'package:serene_music/diagnostics/app_log.dart';

const _dot = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  test('same URL gives the same provider instance', () {
    final a = sereneCoverImage('https://example.com/a.jpg');
    final b = sereneCoverImage('https://example.com/a.jpg');
    expect(identical(a, b), isTrue);
    expect(a, equals(b));
    expect(sereneCoverImage('https://example.com/c.jpg'), isNot(equals(a)));
  });

  test('null and empty give null', () {
    expect(sereneCoverImageOrNull(null), isNull);
    expect(sereneCoverImageOrNull(''), isNull);
    expect(sereneCoverImageOrNull('   '), isNull);
    expect(sereneCoverImageOrNull('https://example.com/a.jpg'), isNotNull);
  });

  test('paths on this device are files, also as Windows writes them', () {
    for (final p in ['/storage/emulated/0/c.jpg', 'file:///tmp/c.jpg', 'C:/music/c.jpg', r'C:\Users\sam\AppData\Roaming\playlist_covers\a.jpg']) {
      expect('${sereneCoverImage(p)}', startsWith('SereneFileCover'), reason: p);
    }
    expect('${sereneCoverImage('https://example.com/a.jpg')}', startsWith('SereneCover'));
  });

  testWidgets('a playlist cover that arrives later shows by itself', (t) async {
    final before = coverRetries;
    coverRetries = const [Duration(milliseconds: 50), Duration(milliseconds: 50), Duration(milliseconds: 50)];
    addTearDown(() => coverRetries = before);
    await t.runAsync(() async {
      final dir = Directory.systemTemp.createTempSync('serene_cover');
      final path = '${dir.path}/late.png';
      Timer(const Duration(milliseconds: 70), () => File(path).writeAsBytesSync(base64.decode(_dot)));
      final got = Completer<ImageInfo>();
      sereneCoverImage(path).resolve(ImageConfiguration.empty).addListener(ImageStreamListener((i, _) => got.complete(i), onError: (e, _) => got.completeError(e)));
      expect((await got.future.timeout(const Duration(seconds: 5))).image.width, 1);
      dir.deleteSync(recursive: true);
    });
  });

  test('songs without a picture address are in the log, each once', () async {
    noteNoCover('song-1');
    noteNoCover('song-2');
    logNoCovers();
    noteNoCover('song-1');
    logNoCovers();
    final said = AppLog.waiting.where((l) => l.contains('no picture address')).toList();
    expect(said, hasLength(1));
    expect(said.single, contains('[cover] 2 on Home have no picture address: song-1, song-2'));
    await AppLog.resetForTests();
  });

  test('precacheCovers ignores empty and local entries', () async {
    await precacheCovers(['', '/x/y.jpg']);
  });
}
