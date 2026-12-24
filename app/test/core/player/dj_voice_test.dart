import 'dart:async';

// ignore: depend_on_referenced_packages
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/dj_voice.dart';

void main() {
  late List<String> did;
  late Completer<String?> line;
  late Completer<bool> spoken;
  late DjVoice v;
  // Made inside the fake clock, or its futures would run outside it.
  void make() {
    did = [];
    line = Completer();
    spoken = Completer();
    v = DjVoice(
      line: (c, n) => line.future,
      speak: (t) {
        did.add('speak $t');
        return spoken.future;
      },
      stopSpeaking: () async => did.add('hush'),
      duck: (on) => did.add('duck $on'),
      log: (_) {},
    );
  }

  test('speaks between the songs with the music low', () {
    fakeAsync((a) {
      make();
      v.onNext('a', 'b');
      line.complete('Next up');
      a.flushMicrotasks();
      v.onAdvanced('b');
      a.flushMicrotasks();
      expect(did, ['duck true', 'speak Next up']);
      spoken.complete(true);
      a.flushMicrotasks();
      expect(did.last, 'duck false');
    });
  });

  test('a late line, a failed one and one for another song are dropped', () {
    fakeAsync((a) {
      make();
      v.onNext('a', 'b');
      v.onAdvanced('b');
      line.complete('late');
      a.flushMicrotasks();
      expect(did, isEmpty);
      v.onNext('b', 'c');
      a.flushMicrotasks();
      v.onAdvanced('x');
      a.flushMicrotasks();
      expect(did, isEmpty);
      line = Completer();
      v.onNext('x', 'd');
      line.completeError(StateError('no'));
      a.flushMicrotasks();
      v.onAdvanced('d');
      a.flushMicrotasks();
      expect(did, isEmpty);
    });
  });

  test('a pause hushes it; a voice that never ends lets the music back up', () {
    fakeAsync((a) {
      make();
      v.onNext('a', 'b');
      line.complete('Hi');
      a.flushMicrotasks();
      v.onAdvanced('b');
      a.flushMicrotasks();
      v.stop();
      expect(did, ['duck true', 'speak Hi', 'duck false', 'hush']);
      did.clear();
      v.onNext('b', 'c');
      a.flushMicrotasks();
      v.onAdvanced('c');
      a.elapse(const Duration(seconds: 25));
      expect(did, ['duck true', 'speak Hi', 'hush', 'duck false']);
    });
  });
}
