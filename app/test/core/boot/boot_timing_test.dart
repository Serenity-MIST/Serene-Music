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

  test('summary line follows home_data_ready', () {
    final console = <String>[];
    final t = BootTiming(consoleSink: console.add, fileSink: (_) {});
    for (final s in [
      BootStep.main,
      BootStep.coreReady,
      BootStep.firstFrame,
      BootStep.homeDataReady,
    ]) {
      t.mark(s);
    }
    expect(console.length, 5);
    expect(console[3], startsWith('[boot] step=home_data_ready '));
    expect(
      console[4],
      matches(
        r'^\[boot\] summary core_ready=\d+ first_frame=\d+ home_data_ready=\d+$',
      ),
    );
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
