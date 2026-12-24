import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/open_target.dart';
import 'package:serene_music/core/player/player_errors.dart';

void main() {
  test('refused, expired and gone links are refused; throttling and timeouts are not', () {
    for (final s in [401, 403, 404, 410]) {
      expect(isRefusedLinkStatus(s), isTrue, reason: '$s');
    }
    for (final s in [null, 200, 206, 408, 429, 500, 503]) {
      expect(isRefusedLinkStatus(s), isFalse, reason: '$s');
    }
  });

  test('a link answering 403 reads as 403 (the YouTube case in the 21 Dec log)', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) {
      r.response.statusCode = r.headers.value('user-agent') == 'the app' && r.headers.value('range') != 'bytes=0-0' ? 403 : 500;
      r.response.close();
    });
    final status = await probeLinkStatus('http://127.0.0.1:${server.port}/x', const {'user-agent': 'the app'});
    await server.close(force: true);
    expect(status, 403);
  });

  test('a link that cannot be reached is null (no signal), and files are null', () async {
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = s.port;
    await s.close(force: true);
    expect(await probeLinkStatus('http://127.0.0.1:$port/x', const {}), isNull);
    expect(await probeLinkStatus('file:///a.m4a', const {}), isNull);
  });
}
