// Side-by-side renders of builder C's screens against the mockups.
// Run: flutter test test/ui/you/compare_c_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/you/sources_list_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/sources_priority_sheet.dart';
import 'package:serene_music/ui/mobile/you/sync_page.dart';
import 'package:serene_music/ui/mobile/you/sync_restore_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;
import 'package:serene_music/ui/mobile/you/your_data_page.dart';

import '../../../tool/compare/harness.dart';
import 'mockup_c.dart';

Widget _screen(Widget page, {bool updateReady = true}) => ProviderScope(overrides: mockupOverridesC(MockupBackendC(updateReady: updateReady)), child: page);

/// Music sources with the provider priority sheet already open (row 2 mid-drag).
class _WithSheet extends StatefulWidget {
  const _WithSheet();
  @override
  State<_WithSheet> createState() => _WithSheetState();
}

class _WithSheetState extends State<_WithSheet> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = ProviderScope.containerOf(context);
      showSereneSheet<void>(context, builder: (_) => UncontrolledProviderScope(container: c, child: const ProviderPrioritySheet(pinLifted: 1)));
    });
  }

  @override
  Widget build(BuildContext context) => const SourcesPage();
}

void main() {
  StaggerIn.enabled = false;
  compareTest('02-3-music-sources', () => _screen(const SourcesPage(), updateReady: false));
  compareTest('02-3-music-sources-2src', () => ProviderScope(overrides: mockupOverridesC(RealLikeBackendC()), child: const SourcesPage()));
  compareTest('02-5-sources-and-plugins-builtin', () => ProviderScope(overrides: mockupOverridesC(RealLikeBackendC()), child: const SourcesListPage()));
  compareTest('02-4-your-data', () => _screen(const YourDataPage()));
  compareTest('02-5-sources-and-plugins', () => _screen(const SourcesListPage()));
  compareTest('02-6-provider-priority', () => _screen(const _WithSheet(), updateReady: false));
  compareTest('02-7-sync-and-restore', () => _screen(const SyncPage()));
  compareTest('02-8-restore-on-a-new-device', () => _screen(const RestoreNewDevicePage()));
}
