import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/log_safe.dart';

void main() {
  test('why something failed: one short line, without its web address', () {
    final e = Exception('no answer from https://abc.example.com/rest?key=SECRET\nstack');
    expect(logReason(e), 'Exception: no answer from https://abc.example.com/…');
    expect(logReason(Exception('x' * 500)).length, 201);
  });

  test('a failed handshake keeps its reason, which is on the second line', () {
    const e = HandshakeException('Handshake error in client', OSError('\n\tCERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate(handshake.cc:393)', 0));
    expect(logReason(e), contains('CERTIFICATE_VERIFY_FAILED: unable to get local issuer certificate'));
  });

  test('strips the path and the query, keeps the host', () {
    expect(logSafe('open https://cdn.example.com/a/b/song.mp3?token=SECRET&x=1 failed'), 'open https://cdn.example.com/… failed');
  });

  test('the relay URL keeps host:port and drops the token path', () {
    expect(logSafe('Failed to open http://127.0.0.1:41234/tok3n/track-1'), 'Failed to open http://127.0.0.1:41234/…');
  });

  test('text without a URL is left alone', () {
    const s = 'stream ended early (no sound after 20 s)';
    expect(logSafe(s), s);
    expect(logSafe(''), '');
  });

  test('several URLs, quotes and trailing punctuation', () {
    expect(
      logSafe('tried "https://a.example.org/x?y=1", then http://b.example.org/z.'),
      'tried "https://a.example.org/…", then http://b.example.org/….',
    );
  });

  test('a URL with no path stays short', () {
    expect(logSafe('see https://example.com'), 'see https://example.com');
    expect(logSafe('see https://example.com/'), 'see https://example.com');
  });

  test('file links are hidden', () {
    expect(logSafe('cannot read file:///data/user/0/music.serene.app/files/t1.mp3'), 'cannot read file://…');
  });

  test('a media_kit style error message', () {
    expect(
      logSafe('Failed to open https://rr3.googlevideo.com/videoplayback?expire=1&sig=AAA.'),
      'Failed to open https://rr3.googlevideo.com/….',
    );
  });

  group('urlHost', () {
    test('host, and host:port when explicit', () {
      expect(urlHost('https://cdn.example.com/a?b=1'), 'cdn.example.com');
      expect(urlHost('http://127.0.0.1:41234/tok/t1'), '127.0.0.1:41234');
    });
    test('empty when there is no host', () {
      expect(urlHost('not a url'), '');
      expect(urlHost('file:///a.mp3'), '');
    });
  });
}
