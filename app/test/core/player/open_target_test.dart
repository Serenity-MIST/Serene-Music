// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/open_target.dart';

const source = 'https://cdn.example.com/a/song.mp3';
const relayed = 'http://127.0.0.1:41234/tok/t1';
const hdr = {'Authorization': 'Bearer x'};

void main() {
  Future<OpenTarget> choose({
    String url = source,
    Map<String, String> headers = hdr,
    bool overridden = false,
    bool dropping = false,
    required RelayCall relay,
    List<String>? logs,
    Duration timeout = relayTimeout,
  }) => chooseOpenTarget(
    url: url,
    headers: headers,
    overridden: overridden,
    dropping: dropping,
    relay: relay,
    log: logs?.add,
    timeout: timeout,
  );

  test('the relay URL is opened when the core returns one, with no headers', () async {
    final t = await choose(relay: () async => relayed);
    expect(t.url, relayed);
    expect(t.headers, isEmpty);
  });

  test('the core returned the same URL: direct link, headers kept', () async {
    final t = await choose(relay: () async => source);
    expect(t.url, source);
    expect(t.headers, hdr);
  });

  test('a saved song comes back as a file URL: no headers', () async {
    final t = await choose(relay: () async => 'file:///data/songs/t1.mp3');
    expect(t.url, startsWith('file:'));
    expect(t.headers, isEmpty);
  });

  test('a throw falls back to the direct link with its headers, and logs', () async {
    final logs = <String>[];
    final t = await choose(relay: () async => throw StateError('core down'), logs: logs);
    expect(t.url, source);
    expect(t.headers, hdr);
    expect(logs, ['[player] relay unavailable, direct link']);
  });

  test('a relay that takes more than 16 s falls back (fake clock)', () {
    fakeAsync((fa) {
      OpenTarget? got;
      final logs = <String>[];
      choose(relay: () => Future<String>.delayed(const Duration(seconds: 60), () => relayed), logs: logs).then((t) => got = t);
      fa.elapse(const Duration(seconds: 15));
      expect(got, isNull, reason: 'still waiting at 15 s');
      fa.elapse(const Duration(seconds: 2));
      expect(got!.url, source);
      expect(got!.headers, hdr);
      expect(logs, ['[player] relay unavailable, direct link']);
    });
  });

  test('a relay that answers in 14 s is used (fake clock)', () {
    fakeAsync((fa) {
      OpenTarget? got;
      choose(relay: () => Future<String>.delayed(const Duration(seconds: 14), () => relayed)).then((t) => got = t);
      fa.elapse(const Duration(seconds: 15));
      expect(got!.url, relayed);
    });
  });

  test('the network-drop hook goes to the unreachable address and never asks the relay', () async {
    var asked = false;
    final t = await choose(dropping: true, relay: () async {
      asked = true;
      return relayed;
    });
    expect(asked, isFalse);
    expect(t.url, unreachableUrl);
    expect(t.headers, isEmpty);
  });

  test('files are left alone while dropping, and the relay is not asked', () async {
    var asked = false;
    final t = await choose(url: 'file:///a.mp3', headers: const {}, dropping: true, relay: () async {
      asked = true;
      return relayed;
    });
    expect(asked, isFalse);
    expect(t.url, 'file:///a.mp3');
  });

  test('a test-tone override is opened as it is, no relay', () async {
    var asked = false;
    final t = await choose(overridden: true, relay: () async {
      asked = true;
      return relayed;
    });
    expect(asked, isFalse);
    expect(t.url, source);
  });

  group('probe target', () {
    test('is the original stream host and port', () {
      final p = probeTarget(source)!;
      expect((p.host, p.port), ('cdn.example.com', 443));
      expect(probeTarget('http://cdn.example.com:8080/x')!.port, 8080);
      expect(probeTarget('http://cdn.example.com/x')!.port, 80);
    });

    test('is never the relay address, even if given by mistake', () {
      expect(probeTarget(relayed), isNull);
      expect(probeTarget('http://localhost:1/x'), isNull);
    });

    test('a file has nothing to probe', () {
      expect(probeTarget('file:///a.mp3'), isNull);
      expect(probeTarget(null), isNull);
    });
  });
}
