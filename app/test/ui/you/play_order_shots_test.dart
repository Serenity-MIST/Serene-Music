// Renders the Play order row and dialog at 360 dp (plain and 1.3x text). Copy
// build/screens/s3-*.png to plans/phone-shots/downloads-040/.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/play_order.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/sources_list_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'fakes.dart';
import 'mockup_c.dart';
import 'render360.dart';

Widget _sources() => ProviderScope(
  overrides: [...hostOverrides(RealLikeBackendC())],
  child: const Scaffold(body: SafeArea(child: SourcesListPage())),
);

class _Opener extends StatefulWidget {
  const _Opener();
  @override
  State<_Opener> createState() => _OpenerState();
}

class _OpenerState extends State<_Opener> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The dialog route sits above this page's scope, so hand it the same container.
      final c = ProviderScope.containerOf(context);
      showSereneDialog<void>(context, semanticLabel: 'Play order', builder: (_) => UncontrolledProviderScope(container: c, child: const PlayOrderDialog()));
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Widget _dialog(bool online) {
  final b = RealLikeBackendC();
  if (online) b.order = api.PlayOrder.onlineFirst;
  return ProviderScope(overrides: [...hostOverrides(b)], child: const Scaffold(body: _Opener()));
}

void main() {
  StaggerIn.enabled = false;
  for (final (suffix, scale) in [('', 1.0), ('-1.3x', 1.3)]) {
    testWidgets('sources row $suffix', (t) async {
      // Tall enough to show the whole page, so the row is on screen.
      await render360(t, 's3-sources-row$suffix', _sources(), height: 3200, textScale: scale);
    });
    testWidgets('sources main $suffix', (t) => render360(t, 's3-sources-main$suffix', ProviderScope(overrides: [...hostOverrides(RealLikeBackendC())], child: const Scaffold(body: SafeArea(child: SourcesPage()))), height: 3200, textScale: scale));
    testWidgets('playback $suffix', (t) => render360(t, 's3-playback$suffix', ProviderScope(overrides: [...hostOverrides(RealLikeBackendC())], child: const Scaffold(body: SafeArea(child: PlaybackPage()))), height: 3200, textScale: scale));
    testWidgets('dialog phone first $suffix',(t) => render360(t, 's3-play-order$suffix', _dialog(false), textScale: scale));
    testWidgets('dialog online first $suffix', (t) => render360(t, 's3-play-order-online$suffix', _dialog(true), textScale: scale));
  }
}
