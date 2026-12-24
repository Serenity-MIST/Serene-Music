import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/car/nightly.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> saved;
  late List<String> calls;
  late int ran;
  late bool fails;
  late Nightly n;
  setUp(() {
    saved = {};
    calls = [];
    ran = 0;
    fails = false;
    n = Nightly(
      read: (k) async => saved[k],
      run: () async {
        ran++;
        if (fails) throw StateError('x');
        return 'ok';
      },
      log: (_) {},
      call: (m, [a]) async => calls.add('$m ${a ?? ''}'.trim()),
    );
  });

  test('on by default, and says it is ready after it can listen', () async {
    await n.start();
    expect(calls, ['nightSchedule {on: true}', 'nightReady']);
    saved[nightlyKey] = 'false';
    calls.clear();
    await n.start();
    expect(calls.first, 'nightSchedule {on: false}');
  });

  test('true only when the work was done; two at once run one', () async {
    const c = MethodCall('runNightly');
    final both = await Future.wait([n.onCall(c), n.onCall(c)]);
    expect(both.where((r) => r == true), hasLength(1));
    expect(ran, 1);
    fails = true;
    expect(await n.onCall(c), false);
    fails = false;
    saved[nightlyKey] = 'false';
    expect(await n.onCall(c), false);
    expect(ran, 2);
  });
}
