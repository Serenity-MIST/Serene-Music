import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/log_sender.dart';

void main() {
  test('a code is easy to type over, and new each time', () {
    final codes = {for (var i = 0; i < 200; i++) newLogCode()};
    expect(codes, hasLength(200));
    for (final c in codes) {
      expect(c, matches(RegExp(r'^[2-9A-HJKMNP-Z]{4}-[2-9A-HJKMNP-Z]{4}-[2-9A-HJKMNP-Z]{4}$')));
    }
  });

  test('the name is the same however the code is typed, and is not the code', () async {
    final id = await logId('K7QM-4XPA-9TRD');
    expect(id, matches(RegExp(r'^[0-9a-f]{32}$')));
    expect(await logId(' k7qm 4xpa9trd '), id);
    expect(await logId('K7QM-4XPA-9TRE'), isNot(id));
  });

  group('sending', () {
    late HttpServer server;
    late Directory tmp;
    late File log;
    late Map<String, dynamic> got;
    String? apikey;
    late int port;
    var status = 204;
    var answer = '';
    setUp(() async {
      status = 204;
      answer = '';
      tmp = await Directory.systemTemp.createTemp('serene_send');
      log = File('${tmp.path}/a.md')..writeAsStringSync('Kabza De Small, café\n' * 5000);
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      port = server.port;
      server.listen((q) async {
        expect(q.uri.path, '/rest/v1/rpc/serene_send_log');
        apikey = q.headers.value('apikey');
        got = jsonDecode(await utf8.decodeStream(q)) as Map<String, dynamic>;
        q.response.statusCode = status;
        q.response.write(answer);
        await q.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });
    Future<String> send() => sendLog(log, url: 'http://127.0.0.1:$port', key: 'sb_publishable_x');

    test('the log goes locked, and the code opens it with read-log.mjs', () async {
      final code = await send();
      expect(apikey, 'sb_publishable_x');
      expect(got['p_id'], await logId(code));
      final sent = jsonEncode(got);
      expect(sent, isNot(contains(code)));
      expect(sent, isNot(contains(code.replaceAll('-', ''))));

      File('${tmp.path}/body.txt').writeAsStringSync(got['p_body'] as String);
      final script = File('../scripts/read-log.mjs').absolute.uri;
      Future<ProcessResult> open(String c) => Process.run('node', [
        '--input-type=module',
        '-e',
        "import{openLog,logId}from'$script';import{readFileSync}from'node:fs';"
            "const c='$c';process.stdout.write(logId(c)+openLog(readFileSync('${tmp.path}/body.txt','utf8'),c));",
      ], stdoutEncoding: utf8);
      final right = await open(code.toLowerCase());
      expect(right.stderr, isEmpty);
      expect(right.stdout, '${got['p_id']}${log.readAsStringSync()}');
      expect((await open(newLogCode())).exitCode, isNot(0));
    }, skip: Process.runSync('which', ['node']).exitCode != 0 ? 'needs node' : false);

    test('every failure is one plain line', () async {
      Future<void> says(String line) => expectLater(send(), throwsA(isA<LogSendFailure>().having((e) => e.message, 'message', contains(line))));
      status = 404;
      await says("isn't set up");
      status = 400;
      answer = '{"message":"log box full"}';
      await says('no room');
      status = 500;
      answer = '';
      await says('could not be sent (500)');
      await server.close(force: true);
      await says('No connection');
    });

    test('a build without the project says so', () async {
      await expectLater(sendLog(log, url: '', key: ''), throwsA(isA<LogSendFailure>()));
    });
  });
}
