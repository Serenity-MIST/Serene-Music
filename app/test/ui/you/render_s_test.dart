// Renders the Alarm, Downloads list and Hidden pages at a real 360 dp phone, for looking at.
// Run: flutter test test/ui/you/render_s_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/ui/mobile/you/alarm_page.dart';
import 'package:serene_music/ui/mobile/you/downloads_list_page.dart';
import 'package:serene_music/ui/mobile/you/hidden_page.dart';
import 'package:serene_music/ui/mobile/you/sources_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import 'mockup_b.dart';
import 'mockup_c.dart' show RealLikeBackendC, mockupOverridesC;
import 'render360.dart';

Widget _b(Widget page) => ProviderScope(overrides: mockupOverrides(), child: page);

void main() {
  StaggerIn.enabled = false;
  testWidgets('render 360dp alarm', (t) => render360(t, '360-alarm', _b(const AlarmPage()), height: 2000));
  testWidgets('render 360dp downloads list', (t) => render360(t, '360-downloads-list', _b(const DownloadsListPage()), height: 2000));
  testWidgets('render 360dp hidden', (t) => render360(t, '360-hidden', _b(const HiddenPage()), height: 1800));
  testWidgets('render 360dp sources', (t) => render360(t, '360-sources', ProviderScope(overrides: mockupOverridesC(RealLikeBackendC()), child: const SourcesPage()), height: 2200));
}
