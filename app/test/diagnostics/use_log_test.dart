import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/design/desktop/pc_kit.dart';
import 'package:serene_music/diagnostics/app_log.dart';
import 'package:serene_music/diagnostics/core_calls.dart';
import 'package:serene_music/diagnostics/log_markdown.dart';
import 'package:serene_music/diagnostics/pc_watch.dart';
import 'package:serene_music/diagnostics/slow_watch.dart';
import 'package:serene_music/diagnostics/use_log.dart';

final _broken = FutureProvider<int>((ref) async => throw StateError('no such table'), name: 'albums', retry: (_, _) => null);

void main() {
  setUp(ScreenNow.reset);

  group('presses and messages', () {
    tearDown(() async {
      desktopOverride = null;
      await AppLog.resetForTests();
    });

    Future<String> logOf(WidgetTester t, Widget child, Future<void> Function() act) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Center(child: child))));
      await act();
      await t.pumpAndSettle();
      return AppLog.waiting.join();
    }

    testWidgets('the phone names the button by its words and says the message, once', (t) async {
      final text = await logOf(
        t,
        Builder(builder: (c) => SerenePressable(onTap: () => showSereneMessage(c, 'Added to Evening Calm'), child: const Text('Add to playlist'))),
        () => t.tap(find.text('Add to playlist')),
      );
      expect("[tap] pressed 'Add to playlist' on Home".allMatches(text), hasLength(1));
      expect('[message] shown on Home: Added to Evening Calm'.allMatches(text), hasLength(1));
    });

    testWidgets('a PC button is said once, and typed words never', (t) async {
      desktopOverride = true;
      final text = await logOf(
        t,
        Column(mainAxisSize: MainAxisSize.min, children: [
          SerenePressable(onTap: () {}, child: const Text('Play all')),
          PcTap(onTap: () {}, child: SizedBox(width: 200, child: IgnorePointer(child: TextField(controller: TextEditingController(text: 'my secret'))))),
        ]),
        () async {
          await t.tap(find.text('Play all'));
          await t.tap(find.byType(PcTap).last);
        },
      );
      expect("pressed 'Play all' on Home".allMatches(text), hasLength(1));
      expect(text, contains('pressed something without a name'));
      expect(text, isNot(contains('my secret')));
    });
  });

  testWidgets('calls to the core: what failed, what was slow, and a tally', (t) async {
    final said = <String>[];
    final calls = CoreCalls(log: said.add);
    calls
      ..done('queue', const Duration(milliseconds: 3))
      ..done('search', const Duration(milliseconds: 2400))
      ..done('search', const Duration(milliseconds: 2500))
      ..done('home_shelves', const Duration(milliseconds: 40), error: 'offline https://x.test/a?token=1')
      ..done('is_liked', const Duration(milliseconds: 80), onScreen: true);
    expect(said, [
      'search took 2400 ms, on Home',
      'home_shelves failed after 40 ms on Home: offline https://x.test/…',
      'is_liked took 80 ms, and the screen waited for it, on Home',
    ]);
    await t.pump(const Duration(minutes: 1));
    expect(said.last, 'last minute: 5 calls; search 2x up to 2500 ms, is_liked 1x up to 80 ms, home_shelves 1x up to 40 ms (1 did not work), queue 1x up to 3 ms');
  });

  test('a page that can not load is said once', () async {
    final said = <String>[];
    final c = ProviderContainer(observers: [FailedPages(log: said.add)]);
    addTearDown(c.dispose);
    for (var i = 0; i < 2; i++) {
      await expectLater(c.read(_broken.future), throwsStateError);
      c.invalidate(_broken);
    }
    expect(said.map((l) => l.split('\n').first), ['failed to load albums on Home: Bad state: no such table']);
  });

  testWidgets('standing still is said, a late blink is not', (t) async {
    final said = <String>[];
    var now = DateTime(2026);
    final w = StandstillWatch(log: said.add, clock: () => now)..start();
    void after(int ms) {
      now = now.add(Duration(milliseconds: ms));
      w.look();
    }

    after(1000);
    after(1800);
    expect(said, isEmpty);
    after(5200);
    after(3600 * 1000);
    expect(said, ['slow: Serene stood still for 4.2 s on Home', 'nothing ran for 3599.0 s: the device slept, or Serene stood still, on Home']);
    w.stop();
  });

  test('settings: choices in full, anything personal only by size', () {
    expect(settingText('crossfade', '6'), 'crossfade 6');
    expect(settingText('theme', '"dark"'), 'theme dark');
    expect(settingText('profile', '{"name":"Sam"}'), 'profile (set, 14 letters)');
    expect(settingText('display_name', '"Sam Smith"'), 'display_name (set, 11 letters)');
  });

  test('the PC in words', () {
    expect(pcModelText({'maker': 'Dell Inc.', 'model': 'XPS 13', 'processor': 'Core i7'}, 'Windows 11'), 'Dell Inc. XPS 13 · Core i7 · Windows 11');
    expect(pcSoundText({'name': 'Headphones', 'volume': 40, 'muted': true, 'hz': 48000, 'channels': 2}), 'speakers: Headphones, volume 40% (MUTED), 48000 Hz, 2 channels');
    expect(pcSoundText({}), 'no speakers or headphones');
  });

  test('the file ends with one story in order, and sorts the new lines', () {
    final app = parseLog("10:00:00.000 [day] 2026-12-27\n10:00:01.000 [tap] pressed 'Failed downloads' on Home\n10:00:03.000 [core-call] search failed after 3 ms: x\n", 'app');
    final core = parseLog('2026-12-27 10:00:02.000 INFO serene_catalog::search: search ms=3\n', 'core');
    expect(app.first.category, 'Taps and messages');
    expect(app.first.level, 'INFO');
    expect(app.last.category, 'Calls to the core');
    final md = formatLogMarkdown(header: const {}, sources: const [], core: core, app: app);
    final story = md.substring(md.indexOf('## What happened last'), md.indexOf('## Problems'));
    expect(story.indexOf('[tap]') < story.indexOf('serene_catalog') && story.indexOf('serene_catalog') < story.indexOf('[core-call]'), isTrue);
  });
}
