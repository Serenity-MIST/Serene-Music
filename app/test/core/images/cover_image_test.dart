
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/images/cover_image.dart';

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

  test('local paths give file images', () {
    expect(sereneCoverImage('/storage/emulated/0/c.jpg'), isA<FileImage>());
    expect(sereneCoverImage('file:///tmp/c.jpg'), isA<FileImage>());
    expect(sereneCoverImage(r'C:/music/c.jpg'), isA<FileImage>());
  });

  test('precacheCovers ignores empty and local entries', () async {
    await precacheCovers(['', '/x/y.jpg']);
  });
}
