// Renders the About page's Share logs row at 360 dp (normal, 1.3x text, busy).
// Copy build/screens/share-logs-*.png to plans/phone-shots/logs-100/.
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/log_bundle.dart';
import 'package:serene_music/ui/mobile/you/about_section.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';
import 'render360.dart';

Widget page(List<Override> extra) => ProviderScope(
  overrides: [...hostOverrides(FakeBackend()), appVersionProvider.overrideWithValue('0.4.0'), ...extra],
  child: const AboutPage(),
);

void main() {
  StaggerIn.enabled = false;
  testWidgets('render share logs 360dp', (t) => render360(t, 'share-logs-row', page(const []), height: 1100));
  testWidgets('render share logs 360dp 1.3x', (t) => render360(t, 'share-logs-row-1.3x', page(const []), height: 1300, textScale: 1.3));
  testWidgets('render share logs busy', (t) async {
    final c = Completer<void>();
    final out = Directory.systemTemp.createTempSync('out');
    addTearDown(() {
      try {
        out.deleteSync(recursive: true);
      } catch (_) {}
    });
    await t.runAsync(() async {});
    final w = page([
      shareLogFileProvider.overrideWithValue((f) => c.future),
      logBundleDirProvider.overrideWithValue(() async => out),
      logsDirOverrideProvider.overrideWithValue(out),
      logSupportDirOverrideProvider.overrideWithValue(out),
      logFlushProvider.overrideWithValue(() async {}),
    ]);
    // Tap once the page is up: render360 pumps for a while, so tap through a wrapper that taps after first frame.
    await render360(t, 'share-logs-busy', _Tap(w), height: 1100);
    c.complete();
    await t.pump();
  });
}

class _Tap extends StatefulWidget {
  const _Tap(this.child);
  final Widget child;
  @override
  State<_Tap> createState() => _TapState();
}

class _TapState extends State<_Tap> {
  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 400), () {
      final e = find.byKey(const Key('shareLogsRow')).evaluate();
      if (e.isEmpty) return;
      final box = e.first.renderObject! as RenderBox;
      final p = box.localToGlobal(box.size.center(Offset.zero));
      GestureBinding.instance.handlePointerEvent(PointerDownEvent(position: p));
      GestureBinding.instance.handlePointerEvent(PointerUpEvent(position: p));
    });
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
