// The hint stores: ids persist, skipAll stops everything, resetAll brings them back,
// and any core error means "all off".
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';

void main() {
  group('MemoryHintStore', () {
    test('seen ids persist', () async {
      final s = MemoryHintStore();
      expect(await s.seen(), isEmpty);
      await s.markSeen('np.seek');
      await s.markSeen('np.more');
      expect(await s.seen(), {'np.seek', 'np.more'});
      expect(await s.allOff(), isFalse);
    });

    test('skipAll turns everything off; resetAll brings it all back', () async {
      final s = MemoryHintStore();
      await s.markSeen('a');
      await s.skipAll();
      expect(await s.allOff(), isTrue);
      await s.resetAll();
      expect(await s.allOff(), isFalse);
      expect(await s.seen(), isEmpty);
    });
  });

  group('CoreHintStore', () {
    late Map<String, String> disk;
    CoreHintStore make() => CoreHintStore(
          read: (k) async => disk[k],
          write: (k, v) async => disk[k] = v,
        );
    setUp(() => disk = {});

    test('keys and JSON: a list of ids, and true', () async {
      final s = make();
      await s.markSeen('b');
      await s.markSeen('a');
      expect(jsonDecode(disk['hints.seen']!), ['a', 'b']);
      await s.skipAll();
      expect(disk['hints.off'], 'true');
      // A new store over the same disk sees it all (it survives a restart).
      final again = make();
      expect(await again.seen(), {'a', 'b'});
      expect(await again.allOff(), isTrue);
    });

    test('resetAll clears both', () async {
      final s = make();
      await s.markSeen('a');
      await s.skipAll();
      await s.resetAll();
      expect(await make().seen(), isEmpty);
      expect(await make().allOff(), isFalse);
    });

    test('a core error on read means all off, and nothing throws', () async {
      final s = CoreHintStore(read: (_) async => throw StateError('core down'), write: (_, _) async {});
      expect(await s.allOff(), isTrue);
      expect(await s.seen(), isEmpty);
      await s.markSeen('x'); // does not throw
    });

    test('a core error on write means all off, and nothing throws', () async {
      final s = CoreHintStore(read: (_) async => null, write: (_, _) async => throw StateError('core down'));
      expect(await s.allOff(), isFalse);
      await s.markSeen('x');
      await s.skipAll();
      expect(await s.allOff(), isTrue);
    });

    test('garbage in the store is "nothing seen", not a crash', () async {
      disk['hints.seen'] = '{not json';
      final s = make();
      expect(await s.seen(), isEmpty);
      expect(await s.allOff(), isTrue);
    });

    test('the real bridge, not started, is all off', () async {
      final s = CoreHintStore(); // RustLib is not initialised in unit tests
      expect(await s.allOff(), isTrue);
    });
  });
}
