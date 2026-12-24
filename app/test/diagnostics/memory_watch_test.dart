import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/device_events.dart';
import 'package:serene_music/diagnostics/log_markdown.dart';

late ui.Image _dot;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('memory is read in MB', () {
    expect(memoryMb(), greaterThan(0));
  });

  test('freeing picture memory empties the picture cache', () {
    final cache = PaintingBinding.instance.imageCache;
    freePictureMemory();
    expect(cache.currentSize, 0);
    expect(cache.liveImageCount, 0);
  });

  testWidgets('covers stay for a short look elsewhere and go after two minutes, or when memory is low', (tester) async {
    final cache = PaintingBinding.instance.imageCache;
    final watch = MemoryWatch();
    addTearDown(() => watch.didChangeAppLifecycleState(AppLifecycleState.resumed));
    void keepOne() {
      cache.putIfAbsent(Object(), () => OneFrameImageStreamCompleter(SynchronousFuture(ImageInfo(image: _dot.clone()))));
      expect(cache.currentSize, 1);
    }

    _dot = (await tester.runAsync(() => createTestImage(width: 1, height: 1)))!;
    freePictureMemory();
    keepOne();
    watch.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 90));
    watch.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await tester.pump(const Duration(minutes: 5));
    expect(cache.currentSize, 1);

    watch.didChangeAppLifecycleState(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 121));
    expect(cache.currentSize, 0);

    keepOne();
    watch.didHaveMemoryPressure();
    expect(cache.currentSize, 0);
  });

  test('memory lines sit with the app closes in the Markdown log', () {
    expect(categoryOf('memory', 'left the app: 300 MB, freed pictures, now 220 MB'),
        'Crashes and app closes');
  });

  test('the memory line splits out the pictures', () {
    expect(memoryLine(), matches(RegExp(r'^\d+ MB \(pictures \d+ MB in \d+, live \d+; .+\)$')));
  });

  test('the memory split tells the app\'s own memory from its files', () {
    expect(memorySplit('VmRSS:\t  300000 kB\nRssAnon:\t  204800 kB\nRssFile:\t  102400 kB\n'),
        'held by the app 200 MB, app code and files 100 MB');
    expect(memorySplit(''), 'player and core the rest');
  });

  test('core lines keep their own date, older ones say they have none', () {
    final e = parseLog(
      '12:13:55.800 INFO serene_api::player: old\n2026-12-24 12:13:55.800  WARN serene_api::player: new\n12:14:00.000 INFO serene_api::player: old',
      'core',
    );
    expect(e.map((x) => x.stamp), ['(no date) 12:13:55.800', '2026-12-24 12:13:55.800', '(no date) 12:14:00.000']);
    expect(e[1].level, 'WARN');
  });
}
