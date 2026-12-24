import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/device_events.dart';
import 'package:serene_music/diagnostics/log_markdown.dart';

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
