import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/boot/deferred.dart';

void main() {
  test('nothing runs before the first-frame trigger', () async {
    final trigger = Completer<void>();
    final log = <String>[];
    final done = runDeferred(
      trigger: trigger.future,
      idle: const Duration(milliseconds: 50),
      onStarted: () => log.add('started'),
      onDone: () => log.add('done'),
      soon: [() async => log.add('plugins')],
      later: [() async => log.add('conditions'), () async => log.add('repos')],
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(log, isEmpty);

    trigger.complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    // Plugins start straight after the frame, the rest waits for idle.
    expect(log, ['started', 'plugins']);
    await done;
    expect(log, ['started', 'plugins', 'conditions', 'repos', 'done']);
  });

  test('one failing task does not stop the others', () async {
    final log = <String>[];
    await runDeferred(
      trigger: Future<void>.value(),
      idle: Duration.zero,
      soon: [() async => throw StateError('boom')],
      later: [() async => log.add('ok')],
      onDone: () => log.add('done'),
    );
    expect(log, ['ok', 'done']);
  });
}
