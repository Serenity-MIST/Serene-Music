/// "Send log": locks a log with a code made here, puts it in the Supabase
/// project built into the app, and gives the code to pass on. The server gets
/// the locked log and a name made from the code, never the code itself, so only
/// someone with the code can read it. It is kept for 3 days
/// (supabase/migrations/20261227000000_shared_logs.sql).
///
/// Works without an account and without the core, for when Serene won't start.
/// scripts/read-log.mjs opens a log again.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/dart.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/start_core.dart' show builtInSyncKey, builtInSyncUrl;

const logKeptDays = 3;

/// No 0, O, 1, I or L, which look alike when a code is typed over.
const _letters = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
const _codeLength = 8;

/// The most the server takes, with a little room.
const _mostBytes = 5900000;

/// One plain line for the person.
class LogSendFailure implements Exception {
  const LogSendFailure(this.message);
  final String message;
  @override
  String toString() => message;
}

/// `K7QM-4XPA`: 8 letters from [_letters], about 40 bits. Trying them all
/// at the server within the 3 days a log exists takes 3 million tries a second.
String newLogCode([Random? random]) {
  final r = random ?? Random.secure();
  final c = [for (var i = 0; i < _codeLength; i++) _letters[r.nextInt(_letters.length)]].join();
  return '${c.substring(0, 4)}-${c.substring(4)}';
}

String _plain(String code) => code.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');

Future<List<int>> _derive(String code, String what, int length) async {
  final key = await DartHkdf(hmac: DartHmac(const DartSha256()), outputLength: length).deriveKey(
    secretKey: SecretKeyData(utf8.encode(_plain(code))),
    nonce: utf8.encode('serene-log-v1'),
    info: utf8.encode(what),
  );
  return key.extractBytes();
}

/// The name the log has on the server.
Future<String> logId(String code) async => [for (final b in await _derive(code, 'id', 16)) b.toRadixString(16).padLeft(2, '0')].join();

/// Packed small, locked (ChaCha20-Poly1305), as base64: nonce, text, check.
Future<String> lockLog(List<int> text, String code) async {
  final box = await DartChacha20.poly1305Aead().encrypt(gzip.encode(text), secretKey: SecretKeyData(await _derive(code, 'key', 32)));
  return base64.encode(box.concatenation());
}

/// Asks the project's function [name]; throws [LogSendFailure].
Future<void> _call(Uri project, String key, String name, Map<String, String> body) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.postUrl(project.replace(path: '/rest/v1/rpc/$name')).timeout(const Duration(seconds: 20));
    req.headers.set('apikey', key);
    req.headers.contentType = ContentType.json;
    req.add(utf8.encode(jsonEncode(body)));
    final res = await req.close().timeout(const Duration(minutes: 2));
    final answer = await res.transform(const Utf8Decoder(allowMalformed: true)).join().timeout(const Duration(seconds: 20));
    if (res.statusCode < 300) return;
    if (res.statusCode == 404) throw const LogSendFailure("Sending logs isn't set up on the server yet");
    if (answer.contains('log box full')) throw const LogSendFailure('There is no room for more logs right now. Try again tomorrow');
    throw LogSendFailure('The log could not be sent (${res.statusCode}). Try again');
  } on LogSendFailure {
    rethrow;
  } on TimeoutException {
    throw const LogSendFailure('The connection is too slow. Try again');
  } on IOException {
    throw const LogSendFailure('No connection. Check your internet and try again');
  } finally {
    client.close(force: true);
  }
}

/// Sends [log] and gives the code that opens it.
Future<String> sendLog(File log, {String url = builtInSyncUrl, String key = builtInSyncKey}) async {
  if (url.isEmpty || key.isEmpty) throw const LogSendFailure("This build of Serene can't send logs. Save the log instead");
  final code = newLogCode();
  final path = log.path;
  // Away from the screen: locking a few MB takes a moment.
  final (id, body) = await Isolate.run(() async => (await logId(code), await lockLog(await File(path).readAsBytes(), code)));
  if (body.length > _mostBytes) throw const LogSendFailure('This log is too big to send. Save the log instead');
  await _call(Uri.parse(url), key, 'serene_send_log', {'p_id': id, 'p_body': body});
  return code;
}

/// Swapped for a fake in tests.
final logSenderProvider = Provider<Future<String> Function(File log)>((ref) => sendLog);
