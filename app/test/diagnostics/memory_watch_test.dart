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
    expect(memoryLine(), matches(RegExp(r'^\d+ MB \(pictures \d+ MB in \d+, live \d+; player and core the rest\)$')));
  });
}
