import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/player/mpv_options.dart';
import 'package:serene_music/core/player/play_timing.dart';

void main() {
  group('first-sound mark', () {
    late DateTime clock;
    late PlayTimeline t;
    void advance(int ms) => clock = clock.add(Duration(milliseconds: ms));

    setUp(() {
      clock = DateTime(2026, 12, 10, 9);
      t = PlayTimeline(now: () => clock);
    });

    test('fires at the first advance past 50 ms, not after 500 ms', () {
      t.begin();
      t.openStart();
      advance(40);
      t.openDone();
      t.arm();
      expect(t.onPosition(Duration.zero, Duration.zero), isFalse, reason: 'the 0:00 report is not sound');
      advance(30);
      expect(t.onPosition(const Duration(milliseconds: 50), Duration.zero), isFalse, reason: 'not more than 50 ms yet');
      advance(20);
      expect(t.onPosition(const Duration(milliseconds: 80), Duration.zero), isTrue);
      expect(t.openToSoundMs, 50);
    });

    test('fires once only', () {
      t.begin();
      t.arm();
      expect(t.onPosition(const Duration(milliseconds: 90), Duration.zero), isTrue);
      expect(t.onPosition(const Duration(milliseconds: 300), Duration.zero), isFalse);
    });

    test('counts from where the song was opened (a resume at 1:20)', () {
      t.begin();
      t.arm();
      const from = Duration(seconds: 80);
      expect(t.onPosition(Duration.zero, from), isFalse);
      expect(t.onPosition(const Duration(seconds: 80, milliseconds: 40), from), isFalse);
      expect(t.onPosition(const Duration(seconds: 80, milliseconds: 70), from), isTrue);
    });

    test('nothing fires before arm', () {
      t.begin();
      expect(t.onPosition(const Duration(seconds: 5), Duration.zero), isFalse);
    });
  });

  group('timing line', () {
    test('format, marks relative to the event, with the tap time', () {
      var clock = DateTime(2026, 12, 10, 9);
      final t = PlayTimeline(now: () => clock);
      final received = clock;
      clock = clock.add(const Duration(milliseconds: 120)); // waited in the event chain
      t.begin(received: received);
      clock = clock.add(const Duration(milliseconds: 5));
      t.openStart();
      clock = clock.add(const Duration(milliseconds: 300));
      t.openDone();
      t.arm();
      clock = clock.add(const Duration(milliseconds: 60));
      expect(t.onPosition(const Duration(milliseconds: 100), Duration.zero), isTrue);
      expect(
        t.line(tapMs: 640, prepared: true),
        '[player] timing: event +0 ms, handled +120 ms, open start +125 ms, open done +425 ms, '
        'first sound +485 ms, tap to sound 640 ms (prepared early: yes)',
      );
    });

    test('without a tap time, and printed once', () {
      final clock = DateTime(2026, 12, 10, 9);
      final t = PlayTimeline(now: () => clock);
      t.begin();
      expect(
        t.line(),
        '[player] timing: event +0 ms, handled +0 ms, open start -, open done -, first sound -',
      );
      expect(t.line(), isNull);
    });

    test('no song being measured gives no line', () {
      expect(PlayTimeline().line(), isNull);
    });
  });

  group('mpv options per kind of file', () {
    test('a saved file gets the small probe caps', () {
      final o = openOptionsFor(openKindOf('file:///data/user/0/music.serene.app/files/downloads/a.m4a'));
      expect(o['demuxer-lavf-probesize'], '262144');
      expect(int.parse(o['demuxer-lavf-probesize']!), lessThan(5000000));
    });

    test('a stream and the relay address get mpv defaults back', () {
      for (final u in ['https://cdn.example.com/a.webm', 'http://127.0.0.1:41234/tok/t1']) {
        final o = openOptionsFor(openKindOf(u));
        expect(o['demuxer-lavf-probesize'], '5000000', reason: u);
        expect(o['demuxer-lavf-analyzeduration'], '0', reason: u);
      }
    });

    test('probesize is never below mpv\'s minimum of 32', () {
      for (final k in OpenKind.values) {
        expect(int.parse(openOptionsFor(k)['demuxer-lavf-probesize']!), greaterThanOrEqualTo(32), reason: '$k');
      }
    });

    test('same keys for both, so a switch never leaves one behind', () {
      for (final k in OpenKind.values) {
        expect(openOptionsFor(k).keys.toSet(), openOptionsFor(OpenKind.network).keys.toSet());
      }
    });

    test('a slow song from the relay is waited for, a dead link is not', () {
      int wait(String u) => int.parse(openOptionsFor(openKindOf(u))['network-timeout']!);
      expect(wait('http://127.0.0.1:41234/tok/t1'), greaterThan(20));
      expect(wait('https://cdn.example.com/a.webm'), 5);
      // The next song from the relay is added while a saved file plays.
      expect(wait('file:///a.m4a'), greaterThan(20));
    });

    test('the switcher only returns options when the kind changes', () {
      final s = OpenOptionSwitcher();
      expect(s.change('https://a.example.com/x'), isNotNull, reason: 'first use sets the defaults');
      expect(s.change('https://b.example.com/y'), isNull);
      final local = s.change('file:///a.m4a');
      expect(local, openOptionsFor(OpenKind.local));
      expect(s.change('file:///b.m4a'), isNull);
      expect(s.change('http://127.0.0.1:1/t'), openOptionsFor(OpenKind.relay), reason: 'restored before a network url');
    });
  });
}
