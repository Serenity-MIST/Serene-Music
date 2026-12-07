// Side-by-side renders of builder B's screens against the mockups.
// Run: flutter test test/ui/you/compare_b_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/alarm_page.dart';
import 'package:serene_music/ui/mobile/you/downloads_list_page.dart';
import 'package:serene_music/ui/mobile/you/downloads_page.dart';
import 'package:serene_music/ui/mobile/you/hidden_page.dart';
import 'package:serene_music/ui/mobile/you/playback_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import '../../../tool/compare/harness.dart';
import 'mockup_c.dart' show MockupBackendC, mockupOverridesC;
import 'mockup_b.dart';
import 'package:serene_music/ui/mobile/you/your_data_page.dart';
import 'render360.dart';

Widget _screen(Widget page) => ProviderScope(overrides: mockupOverrides(), child: page);

void main() {
  StaggerIn.enabled = false;
  compareTest('02-1-playback', () => _screen(const PlaybackPage()));
  compareTest('02-2-downloads', () => _screen(const DownloadsPage()));
  compareTest('04-downloads-scrolled-down', () => _screen(const DownloadsListPage()));
  compareTest('04-alarm', () => _screen(const AlarmPage()));
  compareTest('02-9-hidden-songs-and-artists', () => _screen(const HiddenPage()));

  // The real phone is 360 dp wide, not the mockup's 400: rows must grow to 48 dp. No mockup to compare.
  testWidgets('render 360dp playback', (t) => render360(t, '360-playback', _screen(const PlaybackPage()), height: 2200));
  testWidgets('render 360dp your data', (t) => render360(t, '360-your-data', ProviderScope(overrides: mockupOverridesC(MockupBackendC()), child: const YourDataPage()), height: 1800));
}
