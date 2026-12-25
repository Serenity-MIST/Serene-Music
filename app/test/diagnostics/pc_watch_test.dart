import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/desktop/desktop.dart';
import 'package:serene_music/diagnostics/device_events.dart';
import 'package:serene_music/diagnostics/log_markdown.dart';
import 'package:serene_music/diagnostics/pc_watch.dart';
import 'package:serene_music/diagnostics/slow_watch.dart';

const _m = 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(ScreenNow.reset);

  test('the PC memory line splits what Windows reports', () {
    final t = pcMemoryText({
      'inRam': 500 * _m, 'peak': 660 * _m, 'own': 400 * _m, 'heapUsed': 150 * _m, 'heapHeld': 210 * _m,
      'graphics': 80 * _m, 'graphicsShared': 12 * _m, 'handles': 900, 'drawing': 40, 'threads': 60, 'ramFree': 4000 * _m,
    }, cpu: 3.25);
    expect(t, contains('in RAM 500 MB (most so far 660)'));
    expect(t, contains('player, core and drawing 150, kept but unused 60, screens and the rest 190'));
    expect(t, contains('graphics 80 MB + 12 MB shared'));
  });

  test('the PC line names its graphics card', () {
    expect(pcFactsText({'ram': 16 << 30, 'ramFree': 8 << 30, 'graphics': [{'name': 'Card', 'software': false, 'own': 128 * _m}]}),
        'PC: 16.0 GB of memory (8.0 GB free), graphics: Card (128 MB of its own)');
  });

  test('a jump and each minute get a line, with the pages opened since', () async {
    var mb = 200;
    final lines = <String>[];
    final w = PcWatch(memory: () => mb, ask: () async => null, log: (t, l) => lines.add('[$t] $l'));
    await w.say('at start');
    await w.tick();
    expect(lines, hasLength(1));
    w.page('PcLibrary');
    mb = 260;
    await w.tick();
    expect(lines.last, startsWith('[pc-memory] went up 60 MB: 260 MB (+60); on PcLibrary'));
    expect(lines.last, contains('opened since: PcLibrary'));
    for (var i = 0; i < 4; i++) {
      await w.tick();
    }
    expect(lines, hasLength(3));
    expect(lines.last, contains('each minute: 260 MB; on PcLibrary'));
    w.stop();

    final md = formatLogMarkdown(header: {}, sources: [], core: [],
        app: parseLog([for (final l in lines) '10:00:00.000 $l'].join('\n'), 'app'));
    expect(md, contains('Highest: **260 MB**'));
    expect(md, contains('+60 MB to 260 MB, on PcLibrary'));
    expect(md, contains('## Memory on this PC'));
  });

  testWidgets('a hidden PC window lets its pictures go after two minutes', (tester) async {
    desktopOverride = true;
    addTearDown(() => desktopOverride = null);
    final watch = MemoryWatch();
    watch.didChangeAppLifecycleState(AppLifecycleState.hidden);
    final cache = PaintingBinding.instance.imageCache;
    final dot = (await tester.runAsync(() => createTestImage(width: 1, height: 1)))!;
    cache.putIfAbsent(Object(), () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: dot))));
    expect(cache.currentSize, 1);
    await tester.pump(const Duration(seconds: 121));
    expect(cache.currentSize, 0);
  });
}
