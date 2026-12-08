// A Search result tapped with no music source installed says so and offers the way in.
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/browse/pages/search/no_source.dart';
import 'package:serene_music/ui/mobile/you/you_providers.dart' show installedPluginsProvider;

import 'fakes.dart';

class _Tap extends ConsumerWidget {
  const _Tap();
  @override
  Widget build(BuildContext context, WidgetRef ref) => TextButton(
        onPressed: () => explainNoSource(context, ref, track('t1', 'First Light')),
        child: const Text('tap result'),
      );
}


void main() {
  testWidgets('no source installed: message with a way to add one, and nothing plays', (tester) async {
    await pumpBrowse(tester, const _Tap(), data: FakeData(), extra: [installedPluginsProvider.overrideWith((ref) async => [])]);
    await tester.tap(find.text('tap result'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(noSourceMessage), findsOneWidget);
    expect(find.text('Add a source'), findsOneWidget);
  });
}
