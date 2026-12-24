import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/guests/guest_page.dart';
import 'package:serene_music/core/guests/guest_server.dart';

class _Core implements GuestCore {
  final queued = <({String uid, GuestSong song})>[];
  int searches = 0;
  bool broken = false;
  @override
  Future<List<GuestSong>> search(String text) async {
    searches++;
    if (broken) throw StateError('secret path /data/x');
    return [for (var i = 0; i < 8; i++) (id: 's$i', title: '<b>Song $i</b>', artist: 'A')];
  }

  @override
  Future<String?> add(String id) async {
    final uid = 'u${queued.length}';
    queued.add((uid: uid, song: (id: id, title: id, artist: 'A')));
    return uid;
  }

  @override
  Future<({GuestSong? now, List<({String uid, GuestSong song})> next})> queue() async =>
      (now: (id: 'n', title: 'Now', artist: 'B'), next: [...queued]);
}

void main() {
  late _Core core;
  late PhoneGuestServer s;
  late DateTime now;
  InternetAddress? address = InternetAddress.loopbackIPv4;
  late String url;
  final http = HttpClient();

  setUp(() async {
    core = _Core();
    now = DateTime(2026);
    address = InternetAddress.loopbackIPv4;
    s = PhoneGuestServer(core: core, address: () async => address, now: () => now, log: (_) {});
    await s.start();
    url = (await s.url())!;
  });
  tearDown(() => s.stop());

  Future<(int, String, HttpHeaders)> ask(String path, {Object? body, Map<String, String> headers = const {}, String? from}) async {
    final u = Uri.parse('${from ?? url}$path');
    final q = body == null ? await http.getUrl(u) : await http.postUrl(u);
    if (body != null) q.headers.contentType = ContentType.json;
    headers.forEach((k, v) => q.headers.set(k, v));
    if (body != null) q.write(body is String ? body : jsonEncode(body));
    final r = await q.close();
    return (r.statusCode, await utf8.decodeStream(r), r.headers);
  }

  test('the page opens and lets only its own script run', () async {
    final (code, body, h) = await ask('');
    expect(code, 200);
    expect(body, contains('Add a song'));
    final nonce = RegExp("script-src 'nonce-([^']+)'").firstMatch(h.value('content-security-policy')!)!.group(1)!;
    expect(body, contains('<script nonce="$nonce">'));
    expect(h.value('referrer-policy'), 'no-referrer');
  });

  test('the page never puts text in as HTML', () {
    final p = guestPage('n');
    for (final bad in ['innerHTML', 'outerHTML', 'insertAdjacentHTML', 'document.write', 'http://', 'https://']) {
      expect(p, isNot(contains(bad)));
    }
  });

  test('without the token there is nothing', () async {
    final base = Uri.parse(url).origin;
    expect(RegExp(r'/[0-9a-f]{32}/$').hasMatch(url), isTrue);
    expect((await ask('/', from: base)).$1, 404);
    expect((await ask('/${'0' * 32}/queue', from: base)).$1, 404);
    expect(sameSecret('abc', 'abc'), isTrue);
    expect(sameSecret('ab', 'abc'), isFalse);
    expect(sameSecret('abcd', 'abc'), isFalse);
    expect(sameSecret('', 'abc'), isFalse);
  });

  test('another Host, Origin, kind of body or method is refused', () async {
    expect((await ask('queue', headers: {'host': 'evil.example'})).$1, 400);
    expect((await ask('add', body: {'id': 's1'}, headers: {'origin': 'http://evil.example'})).$1, 403);
    expect((await ask('add', body: {'id': 's1'}, headers: {'content-type': 'text/plain'})).$1, 415);
    expect((await ask('add')).$1, 404);
    expect((await ask('pause', body: <String, Object>{})).$1, 404);
  });

  test('over 4 KB is refused, with and without a length', () async {
    expect((await ask('add', body: {'id': 'x' * 5000})).$1, 413);
    expect((await ask('search?q=${'x' * 5000}')).$1, 413);
    final q = await http.postUrl(Uri.parse('${url}add'));
    q.headers.contentType = ContentType.json;
    q.headers.contentLength = -1;
    q.write('"${'x' * 5000}"');
    expect((await q.close()).statusCode, 413);
  });

  test('search, add, and see it coming', () async {
    final (_, found, _) = await ask('search?q=song');
    expect((jsonDecode(found)['songs'] as List).first, {'id': 's0', 'title': '<b>Song 0</b>', 'artist': 'A'});
    expect((await ask('add', body: {'id': 's0'})).$1, 200);
    final (_, queue, _) = await ask('queue');
    expect(jsonDecode(queue), {
      'now': {'title': 'Now', 'artist': 'B'},
      'next': [
        {'title': 's0', 'artist': 'A'},
      ],
    });
  });

  test('only songs the search showed can be added', () async {
    expect((await ask('add', body: {'id': 's0'})).$1, 404);
    await ask('search?q=song');
    expect((await ask('add', body: {'id': 'private'})).$1, 404);
    expect((await ask('add', body: {'id': 5})).$1, 404);
    expect((await ask('add', body: '[')).$1, 400);
    expect(core.queued, isEmpty);
  });

  test('five waiting songs per guest, more once one has played', () async {
    await ask('search?q=song');
    for (var i = 0; i < 5; i++) {
      expect((await ask('add', body: {'id': 's$i'})).$1, 200);
    }
    expect((await ask('add', body: {'id': 's6'})).$1, 409);
    core.queued.removeAt(0);
    expect((await ask('add', body: {'id': 's6'})).$1, 200);
  });

  test('searching too fast is slowed, and time heals it', () async {
    for (var i = 0; i < 8; i++) {
      expect((await ask('search?q=song')).$1, 200);
    }
    expect((await ask('search?q=song')).$1, 429);
    expect(core.searches, 8);
    now = now.add(const Duration(seconds: 10));
    expect((await ask('search?q=song')).$1, 200);
  });

  test('too many requests of any kind are refused', () async {
    final codes = [for (var i = 0; i < 45; i++) (await ask('queue')).$1];
    expect(codes.where((c) => c == 429), hasLength(5));
  });

  test('a failure says nothing about the phone', () async {
    core.broken = true;
    final (code, body, _) = await ask('search?q=song');
    expect(code, 500);
    expect(body, isNot(contains('secret')));
  });

  test('stops by itself, and a stop closes the door', () async {
    await s.stop();
    expect(await s.isOn(), isFalse);
    expect(await s.url(), isNull);
    await expectLater(ask('queue'), throwsA(isA<SocketException>()));
    final short = PhoneGuestServer(core: core, address: () async => address, stopAfter: const Duration(milliseconds: 30), log: (_) {});
    await short.start();
    expect(await short.isOn(), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(await short.isOn(), isFalse);
  });

  test('each start has a new address', () async {
    await s.stop();
    await s.start();
    expect(Uri.parse((await s.url())!).path, isNot(Uri.parse(url).path));
  });

  test('no Wi-Fi or a public address: it does not start', () async {
    await s.stop();
    address = null;
    await expectLater(s.start(), throwsStateError);
    address = InternetAddress('8.8.8.8');
    await expectLater(s.start(), throwsStateError);
    expect(await s.isOn(), isFalse);
  });

  test('which address: never mobile data, the hotspot before Wi-Fi', () {
    InternetAddress ip(String a) => InternetAddress(a);
    expect(pickGuestAddress([('rmnet_data0', [ip('10.1.2.3')]), ('tun0', [ip('10.8.0.2')])]), isNull);
    expect(pickGuestAddress([('wlan0', [ip('41.1.2.3')])]), isNull);
    expect(
      pickGuestAddress([('rmnet0', [ip('10.1.2.3')]), ('wlan0', [ip('192.168.1.5')]), ('swlan0', [ip('192.168.43.1')])])!.address,
      '192.168.43.1',
    );
    expect(pickGuestAddress([('wlan0', [ip('192.168.1.5')])])!.address, '192.168.1.5');
  });
}
