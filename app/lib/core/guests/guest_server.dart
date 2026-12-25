/// "Pass the aux": a small web page on this phone. Guests on the same Wi-Fi or
/// this phone's hotspot open it to search and add songs. They can do nothing
/// else: no play control, no library, nothing about the person.
///
/// The address holds a random 128-bit token; without it everything is "not
/// found". It listens on the Wi-Fi or hotspot address only, never on mobile
/// data, and stops by itself after three hours.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../ui/mobile/moments/core_hooks.dart' show GuestServer;
import '../bridge/bridge.dart' as api;
import '../bridge/bridge.dart' show Track;
import '../desktop/desktop.dart';
import '../desktop/desktop_guests.dart';
import '../device/device_links.dart' show appLog;
import 'guest_page.dart';

typedef GuestSong = ({String id, String title, String artist});

/// The core calls the page needs; faked in tests.
class GuestCore {
  const GuestCore();

  static GuestSong _song(Track t) => (id: t.id, title: t.title, artist: t.artistDisplay);

  /// The phone's own songs and online ones, the phone's first.
  Future<List<GuestSong>> search(String text) async {
    Future<List<Track>> quiet(Future<List<Track>> f) => f.timeout(const Duration(seconds: 5)).catchError((Object _) => <Track>[]);
    final r = await Future.wait([
      quiet(() async {
        return (await api.searchOffline(text: text, limit: 10)).tracks;
      }()),
      quiet(() async {
        return (await api.search(text: text, kinds: const [api.SearchKind.track], limit: 20)).tracks;
      }()),
    ]);
    final seen = <String>{};
    return [for (final t in r.expand((l) => l)) if (seen.add(t.id)) _song(t)].take(25).toList();
  }

  /// Adds the song to the queue and says which queue entry it became.
  Future<String?> add(String trackId) async {
    final before = {for (final i in (await api.queueState()).items) i.uid};
    final q = await api.addToQueue(trackIds: [trackId]);
    return q.items.where((i) => i.trackId == trackId && !before.contains(i.uid)).firstOrNull?.uid;
  }

  /// The song playing and the ones to come, with their queue entries.
  Future<({GuestSong? now, List<({String uid, GuestSong song})> next})> queue() async {
    final q = await api.queueView(limit: 100);
    final c = q.current;
    return (
      now: c == null ? null : _song(c.track),
      next: [for (final e in q.upcoming) (uid: e.uid, song: _song(e.track))],
    );
  }
}

/// Is [address] one that only this network can reach?
bool isPrivateIpv4(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final b = address.rawAddress;
  return b[0] == 10 || (b[0] == 172 && b[1] >= 16 && b[1] < 32) || (b[0] == 192 && b[1] == 168);
}

/// The address guests can reach: the hotspot first (then the phone gives the
/// network), else Wi-Fi. Mobile data also has private addresses, so only known
/// Wi-Fi and hotspot names count.
InternetAddress? pickGuestAddress(List<(String name, List<InternetAddress> addresses)> interfaces) {
  int rank(String n) {
    if (RegExp(r'^(ap|swlan|softap|wifi_ap|ap_br)').hasMatch(n)) return 0;
    if (RegExp(r'^wlan[1-9]').hasMatch(n)) return 1; // many phones: the hotspot beside Wi-Fi
    if (n.startsWith('wlan') || n.startsWith('wifi')) return 2;
    if (RegExp(r'^(rndis|bt-pan|eth)').hasMatch(n)) return 3;
    return 9;
  }

  final found = [
    for (final (name, addresses) in interfaces)
      if (rank(name.toLowerCase()) < 9)
        for (final a in addresses)
          if (isPrivateIpv4(a)) (rank(name.toLowerCase()), a),
  ]..sort((a, b) => a.$1.compareTo(b.$1));
  return found.firstOrNull?.$2;
}

/// Same time whatever differs, so the token can't be guessed letter by letter.
bool sameSecret(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  var diff = x.length ^ y.length;
  for (var i = 0; i < y.length; i++) {
    diff |= y[i] ^ (i < x.length ? x[i] : 0);
  }
  return diff == 0;
}

/// Lets [burst] requests through at once and [perSecond] after that.
class RateLimit {
  RateLimit({required this.burst, required this.perSecond, required this.now});
  final int burst;
  final double perSecond;
  final DateTime Function() now;
  final Map<String, (double, DateTime)> _left = {};

  bool allow(String who) {
    final t = now();
    if (_left.length > 200) _left.removeWhere((_, v) => t.difference(v.$2) > const Duration(minutes: 1));
    final old = _left[who];
    final have = old == null ? burst.toDouble() : min(burst.toDouble(), old.$1 + t.difference(old.$2).inMilliseconds / 1000 * perSecond);
    _left[who] = (have >= 1 ? have - 1 : have, t);
    return have >= 1;
  }
}

class _Refuse implements Exception {
  const _Refuse(this.status, this.line);
  final int status;
  final String line;
}

class PhoneGuestServer implements GuestServer {
  PhoneGuestServer({
    this.core = const GuestCore(),
    Future<InternetAddress?> Function()? address,
    this.stopAfter = const Duration(hours: 3),
    DateTime Function()? now,
    this.log = appLog,
  }) : _address = address ?? _phoneAddress,
       _now = now ?? DateTime.now;

  final GuestCore core;
  final Future<InternetAddress?> Function() _address;
  final Duration stopAfter;
  final DateTime Function() _now;
  final void Function(String line) log;

  static const maxRequest = 4096;
  static const maxPending = 5;

  HttpServer? _server;
  String _token = '';
  Timer? _timer;
  Future<void> _chain = Future.value();
  int _searching = 0;

  late RateLimit _all;
  late RateLimit _searches;

  /// Songs the page has shown: only these can be added.
  final LinkedHashMap<String, GuestSong> _shown = LinkedHashMap();

  /// Queue entries each guest added that may still be to come.
  final Map<String, Set<String>> _added = {};
  final Set<String> _adding = {};

  static Future<InternetAddress?> _phoneAddress() async {
    final found = [for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) (i.name, i.addresses)];
    return isDesktop ? pickPcGuestAddress(found) : pickGuestAddress(found);
  }

  @override
  bool get available => true;
  @override
  Future<bool> isOn() async => _server != null;

  Future<T> _inOrder<T>(Future<T> Function() f) {
    final r = _chain.then((_) => f());
    _chain = r.then<void>((_) {}, onError: (Object _) {});
    return r;
  }

  @override
  Future<void> start() => _inOrder(_start);

  Future<void> _start() async {
    if (_server != null) return;
    final a = await _address();
    if (a == null) throw StateError(isDesktop ? 'Connect this PC to a network first' : 'Turn on Wi-Fi or your hotspot first');
    if (!isPrivateIpv4(a) && !a.isLoopback) throw StateError('This network is open to everyone, so sharing stays off');
    final r = Random.secure();
    _token = [for (var i = 0; i < 16; i++) r.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
    _all = RateLimit(burst: 40, perSecond: 4, now: _now);
    _searches = RateLimit(burst: 8, perSecond: 0.7, now: _now);
    _shown.clear();
    _added.clear();
    final s = _server = await HttpServer.bind(a, 0);
    s.idleTimeout = const Duration(seconds: 20);
    s.listen((q) => unawaited(_serve(q)), onError: (Object _) {});
    _timer = Timer(stopAfter, () {
      log('[guests] three hours are over');
      unawaited(stop());
    });
    log('[guests] sharing is on');
  }

  @override
  Future<void> stop() => _inOrder(_stop);

  Future<void> _stop() async {
    _timer?.cancel();
    final s = _server;
    _server = null;
    _token = '';
    if (s == null) return;
    await s.close(force: true);
    log('[guests] sharing is off');
  }

  /// The address to open. When the phone changed network the old address is
  /// dead, so sharing moves to the new one (with a new token).
  @override
  Future<String?> url() => _inOrder(() async {
    final s = _server;
    if (s == null) return null;
    final a = await _address();
    if (a == null) return null;
    if (a.address != s.address.address) {
      await _stop();
      await _start();
    }
    final now = _server!;
    return 'http://${now.address.address}:${now.port}/$_token/';
  });

  Future<void> _serve(HttpRequest q) async {
    final r = q.response;
    try {
      final h = r.headers;
      h.set('Cache-Control', 'no-store');
      h.set('X-Content-Type-Options', 'nosniff');
      h.set('Referrer-Policy', 'no-referrer');
      h.set('X-Frame-Options', 'DENY');
      await _answer(q);
    } on _Refuse catch (e) {
      r.statusCode = e.status;
      _json(r, {'error': e.line});
    } catch (e) {
      log('[guests] a request failed: ${e.runtimeType}');
      try {
        r.statusCode = 500;
        _json(r, {'error': 'That did not work. Try again'});
      } catch (_) {} // part of the answer was already sent
    } finally {
      try {
        await r.close();
      } catch (_) {}
    }
  }

  static void _json(HttpResponse r, Object v) {
    r.headers.contentType = ContentType.json;
    r.write(jsonEncode(v));
  }

  Future<void> _answer(HttpRequest q) async {
    final s = _server;
    if (s == null) throw const _Refuse(404, 'Not found');
    final who = q.connectionInfo?.remoteAddress.address ?? '';
    if (!_all.allow(who)) throw const _Refuse(429, 'Slow down a little');

    // Size first, before anything is looked at.
    var size = q.uri.toString().length + max(0, q.contentLength);
    q.headers.forEach((k, v) => size += k.length + v.fold(0, (n, x) => n + x.length + 4));
    if (size > maxRequest) throw const _Refuse(413, 'Too much was sent');

    // Another website that points its own name at this phone sends its own Host.
    final host = '${s.address.address}:${s.port}';
    if (q.headers.value(HttpHeaders.hostHeader) != host) throw const _Refuse(400, 'Wrong address');
    final origin = q.headers.value('origin');
    if (origin != null && origin != 'http://$host') throw const _Refuse(403, 'Wrong address');

    final path = q.uri.pathSegments;
    if (path.isEmpty || !sameSecret(path.first, _token)) throw const _Refuse(404, 'Not found');
    switch ((q.method, path.skip(1).join('/'))) {
      case ('GET', ''):
        // Without the last slash the page's own calls would miss the token.
        if (!q.uri.path.endsWith('/')) throw const _Refuse(404, 'Not found');
        final nonce = base64Url.encode([for (var i = 0; i < 12; i++) Random.secure().nextInt(256)]);
        q.response.headers
          ..contentType = ContentType.html
          ..set(
            'Content-Security-Policy',
            "default-src 'none'; script-src 'nonce-$nonce'; style-src 'nonce-$nonce'; connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
          );
        q.response.write(guestPage(nonce));
      case ('GET', 'search'):
        _json(q.response, await _search(who, q.uri.queryParameters['q'] ?? ''));
      case ('GET', 'queue'):
        _json(q.response, await _queue());
      case ('POST', 'add'):
        _json(q.response, await _add(who, await _body(q)));
      default:
        throw const _Refuse(404, 'Not found');
    }
  }

  Future<Map<String, Object?>> _body(HttpRequest q) async {
    if (q.headers.contentType?.mimeType != 'application/json') throw const _Refuse(415, 'Not found');
    final b = BytesBuilder(copy: false);
    await for (final c in q.timeout(const Duration(seconds: 5))) {
      b.add(c);
      if (b.length > maxRequest) throw const _Refuse(413, 'Too much was sent'); // no length was given
    }
    try {
      return (jsonDecode(utf8.decode(b.takeBytes())) as Map).cast<String, Object?>();
    } catch (_) {
      throw const _Refuse(400, 'That could not be read');
    }
  }

  static Map<String, String> _show(GuestSong s) => {'title': s.title, 'artist': s.artist};

  Future<Object> _search(String who, String raw) async {
    final text = raw.trim();
    if (text.length < 2 || text.length > 100) return {'songs': const <Object>[]};
    if (!_searches.allow(who) || _searching >= 3) throw const _Refuse(429, 'Slow down a little');
    _searching++;
    try {
      final found = await core.search(text);
      for (final s in found) {
        _shown.remove(s.id);
        _shown[s.id] = s;
      }
      while (_shown.length > 500) {
        _shown.remove(_shown.keys.first);
      }
      return {'songs': [for (final s in found) {'id': s.id, ..._show(s)}]};
    } finally {
      _searching--;
    }
  }

  Future<Object> _queue() async {
    final q = await core.queue();
    return {
      'now': q.now == null ? null : _show(q.now!),
      'next': [for (final e in q.next.take(20)) _show(e.song)],
    };
  }

  Future<Object> _add(String who, Map<String, Object?> body) async {
    final id = body['id'];
    final song = id is String ? _shown[id] : null;
    if (song == null) throw const _Refuse(404, 'Search for the song again');
    // One at a time per guest, so two quick taps can't pass the limit together.
    if (!_adding.add(who)) throw const _Refuse(429, 'Slow down a little');
    try {
      final coming = {for (final e in (await core.queue()).next) e.uid};
      final mine = (_added[who] ??= {})..removeWhere((u) => !coming.contains(u));
      if (mine.length >= maxPending) throw const _Refuse(409, 'You have $maxPending songs waiting. Let one play first');
      final uid = await core.add(song.id);
      if (uid != null) mine.add(uid);
      log('[guests] a guest added a song');
      return {'ok': true, ..._show(song)};
    } finally {
      _adding.remove(who);
    }
  }
}

/// The one the app uses.
final phoneGuestServer = PhoneGuestServer();
