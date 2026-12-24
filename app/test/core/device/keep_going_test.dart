// ignore_for_file: depend_on_referenced_packages
import 'dart:async';

import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' show DownloadEvent, DownloadEventKind;
import 'package:serene_music/core/device/device_key.dart';
import 'package:serene_music/core/device/download_keeper.dart';
import 'package:serene_music/core/device/resume_watch.dart';

void main() {
  group('song downloads while hidden', () {
    late int left;
    late bool onScreen;
    late bool allowed;
    late List<String> did;
    late StreamController<DownloadEvent> events;
    DownloadKeeper make() => DownloadKeeper(
      events: () => events.stream,
      countLeft: () async => left,
      show: (n) async {
        did.add('show $n');
        return allowed;
      },
      stop: () async => did.add('stop'),
      onScreen: () => onScreen,
      log: (_) {},
    );
    setUp(() {
      left = 0;
      onScreen = allowed = true;
      did = [];
      events = StreamController<DownloadEvent>.broadcast(sync: true);
    });
    void event(DownloadEventKind k) => events.add(DownloadEvent(kind: k));

    test('starts with the first song, counts down and stops at the end', () {
      fakeAsync((a) {
        final k = make()..start();
        a.elapse(const Duration(seconds: 2));
        expect(did, isEmpty);
        left = 3;
        event(DownloadEventKind.queued);
        event(DownloadEventKind.queued);
        a.elapse(const Duration(seconds: 2));
        left = 2;
        event(DownloadEventKind.done);
        a.elapse(const Duration(seconds: 2));
        left = 0;
        event(DownloadEventKind.done);
        a.elapse(const Duration(seconds: 2));
        expect(did, ['show 3', 'show 2', 'stop']);
        k.dispose();
      });
    });

    test('pausing all sends no event: noticed within 15 seconds', () {
      fakeAsync((a) {
        left = 2;
        final k = make()..start();
        a.elapse(const Duration(seconds: 2));
        left = 0;
        a.elapse(const Duration(seconds: 20));
        expect(did, ['show 2', 'stop']);
        k.dispose();
      });
    });

    test('never started from the background; a refusal is tried on the next look', () {
      fakeAsync((a) {
        left = 2;
        onScreen = false;
        final k = make()..start();
        a.elapse(const Duration(seconds: 2));
        expect(did, isEmpty);
        onScreen = true;
        allowed = false;
        k.look();
        a.elapse(const Duration(seconds: 2));
        allowed = true;
        k.look();
        a.elapse(const Duration(seconds: 2));
        expect(did, ['show 2', 'show 2']);
        k.dispose();
      });
    });
  });

  group('coming back on screen', () {
    test('syncs once after more than 5 s, network first; not when signed out', () {
      fakeAsync((a) {
        final did = <String>[];
        var signedIn = true;
        final w = ResumeWatch(
          checkNetwork: () async => did.add('network'),
          onResumed: () => did.add('back'),
          syncOn: () async => signedIn,
          sync: () async {
            did.add('sync');
            throw StateError('offline');
          },
          now: () => DateTime(2026).add(a.elapsed),
          log: (_) {},
        );
        void away(int seconds) {
          w.didChangeAppLifecycleState(AppLifecycleState.hidden);
          w.didChangeAppLifecycleState(AppLifecycleState.paused);
          a.elapse(Duration(seconds: seconds));
          w.didChangeAppLifecycleState(AppLifecycleState.hidden);
          w.didChangeAppLifecycleState(AppLifecycleState.resumed);
          a.flushMicrotasks();
        }

        away(3);
        expect(did, ['back']);
        did.clear();
        away(6);
        expect(did, ['back', 'network', 'sync']);
        did.clear();
        signedIn = false;
        away(60);
        expect(did, ['back', 'network']);
      });
    });
  });

  test('the key goes to the core and never to the log', () async {
    final log = <String>[];
    String? got;
    await giveCoreItsKey(read: () async => 'SECRET', give: (k) async => got = k, log: log.add);
    expect(got, 'SECRET');
    await giveCoreItsKey(read: () async => 'SECRET', give: (k) async => throw StateError('bad $k'), log: log.add);
    await giveCoreItsKey(read: () async => throw StateError('x'), give: (_) async {}, log: log.add);
    expect(log.length, 2);
    expect(log.join(), isNot(contains('SECRET')));
  });
}
