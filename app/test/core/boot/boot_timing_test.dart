import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/boot/boot_timing.dart';


void main() {
  test('steps are logged in order with ms and dt', () async {
    final console = <String>[];
    final file = <String>[];
    final t = BootTiming(
      consoleSink: console.add,
      fileSink: file.add,
    );
    t.mark(BootStep.main);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    t.mark(BootStep.rustLibLoaded);
    t.mark(BootStep.rustLibLoaded); // repeat ignored
    expect(t.marks.map((m) => m.name), ['main', 'rust_lib_loaded']);
    final re = RegExp(r'^\[boot\] step=(\w+) ms=(\d+) dt=(\d+)$');
    final m1 = re.firstMatch(console[0])!;
    final m2 = re.firstMatch(console[1])!;
    expect(m1.group(1), 'main');
    expect(m1.group(3), '0');
    expect(m2.group(1), 'rust_lib_loaded');
    expect(int.parse(m2.group(2)!), greaterThanOrEqualTo(30));
    expect(
      int.parse(m2.group(3)!),
      int.parse(m2.group(2)!) - int.parse(m1.group(2)!),
    );
    expect(file, console);
    expect(console.length, 2);
  });

  test('one summary, once the app is on screen and Home has its data', () {
    final console = <String>[];
    final t = BootTiming(consoleSink: console.add, fileSink: (_) {}, processAge: () => 5000);
    Iterable<String> summary() => console.where((l) => l.contains('summary'));
    // Started without its screen: Home's data is there long before anyone opens the app.
    for (final s in [BootStep.main, BootStep.coreReady, BootStep.playerReady, BootStep.homeDataReady]) {
      t.mark(s);
    }
    expect(summary(), isEmpty);
    t.mark(BootStep.onScreen);
    t.mark(BootStep.firstFrame);
    expect(
      summary().single,
      matches(RegExp(
        r'^\[boot\] summary before_main=(4\d\d\d|5000) core_ready=\d+ player_ready=\d+ on_screen=\d+ first_frame=\d+ home_data_ready=\d+$',
      )),
    );
  });

  test("the process's age is read from the system", () {
    final a = processAgeMs()!;
    expect(a, inInclusiveRange(1, 3600 * 1000));
  });

  test('lines before the file sink exists are written when it is attached', () {
    final file = <String>[];
    final t = BootTiming(consoleSink: (_) {});
    t.mark(BootStep.main);
    t.mark(BootStep.rustLibLoaded);
    expect(file, isEmpty);
    t.attachFileSink(file.add);
    expect(file.length, 2);
    t.mark(BootStep.coreReady);
    expect(file.length, 3);
    expect(file.first, startsWith('[boot] step=main '));
  });
}
