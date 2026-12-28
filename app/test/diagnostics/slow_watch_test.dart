import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/log_markdown.dart';
import 'package:serene_music/diagnostics/slow_watch.dart';

void main() {
  late List<String> lines;
  late DateTime now;
  late SlowWatch watch;
  var at = 0; // microseconds

  setUp(() {
    lines = [];
    now = DateTime(2026);
    watch = SlowWatch(log: lines.add, clock: () => now);
    at = 0;
    ScreenNow.reset();
  });

  FrameTiming frame(int buildMs, [int rasterMs = 5]) {
    final start = at;
    final built = start + buildMs * 1000;
    final done = built + rasterMs * 1000;
    at = done;
    return FrameTiming(vsyncStart: start, buildStart: start, buildFinish: built, rasterStart: built, rasterFinish: done, rasterFinishWallTime: done);
  }

  test('smooth drawing, and one stray late frame, say nothing', () {
    for (var i = 0; i < 600; i++) {
      watch.frames([frame(i == 200 ? 120 : 8)]);
    }
    expect(lines, isEmpty);
  });

  test('a slow stretch is one line with its screen, and not again at once', () {
    ScreenNow.tab = 2;
    watch.scrolling();
    for (var i = 0; i < 60; i++) {
      watch.frames([frame(i < 41 ? 40 : 8)]);
    }
    expect(lines, ['slow: Library, scrolling, 41 of 60 frames over 33 ms, worst 40 ms, build 40 / raster 5']);
    watch.frames([for (var i = 0; i < 180; i++) frame(50)]);
    expect(lines, hasLength(1));
    now = now.add(const Duration(seconds: 6));
    watch.frames([for (var i = 0; i < 60; i++) frame(50)]);
    expect(lines, hasLength(2));
    expect(lines.last, contains('not scrolling'));
  });

  test('once a minute each page that moved says how smooth it was', () {
    watch.frames([for (var i = 0; i < 30; i++) frame(i < 3 ? 20 : 8)]);
    now = now.add(const Duration(seconds: 61));
    ScreenNow.tab = 2;
    watch.frames([frame(8)]);
    expect(lines, ['smoothness: Home, 30 frames, 3 over 17 ms, 0 over 33 ms, worst 20 ms (build 20 / raster 5)']);
  });

  test('the frames of one effect', () {
    watch.frames([frame(8), frame(8)]);
    final began = DateTime.fromMicrosecondsSinceEpoch(at + 1000);
    watch.frames([frame(8), frame(60), frame(8)]);
    final s = watch.between(began, 0.1);
    expect((s.frames, s.late33), (3, 1));
    expect(watch.between(began.add(const Duration(seconds: 5)), 1).toString(), 'no frames');
  });

  test('a freeze is said at once', () {
    watch.frames([frame(8), frame(1190, 50)]);
    expect(lines.single, 'slow: Home, not scrolling, 1 of 2 frames over 33 ms, worst 1190 ms, build 1190 / raster 50');
  });

  test('lists and pictures: only the ones over 500 ms, gathered', () {
    final quick = watch.list();
    now = now.add(const Duration(milliseconds: 300));
    quick();
    expect(lines, isEmpty);

    final covers = [for (var i = 0; i < 10; i++) watch.picture()];
    now = now.add(const Duration(milliseconds: 900));
    covers.first();
    covers.first(); // told twice, counted once
    expect(lines, ['slow picture: Home, 1 took over 500 ms, worst 900 ms, 9 still waiting']);
    now = now.add(const Duration(seconds: 6));
    covers[1]();
    expect(lines, hasLength(2));
  });

  testWidgets('knows the page on top, by tab and over the whole app', (tester) async {
    final root = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: root, navigatorObservers: [ScreenWatch()], home: const SizedBox()));
    expect(ScreenNow.name, 'Home');
    root.currentState!.push(MaterialPageRoute<void>(settings: const RouteSettings(name: 'SyncPage'), builder: (_) => const SizedBox()));
    expect(ScreenNow.name, 'SyncPage');
    root.currentState!.pop();
    expect(ScreenNow.name, 'Home');
  });

  test('software graphics are told from a real driver', () {
    expect(graphicsText(['libEGL_swiftshader.so', 'libGLESv2_swiftshader.so']), contains('drawn by software'));
    expect(graphicsText(['libGLES_mali.so']), 'libGLES_mali.so');
  });

  test('slow lines have their own part in the Markdown log', () {
    expect(categoryOf('slow', 'slow picture: Home, 1 took over 500 ms'), 'Slow moments');
  });
}
