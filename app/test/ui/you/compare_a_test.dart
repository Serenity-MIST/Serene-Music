// Side-by-side renders of Profile, Settings, Stats and Recap against their mockups.
// Run: flutter test test/ui/you/compare_a_test.dart
// Output: build/screens/compare/<name>.png (mockup | Flutter | difference)
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/browse/widgets.dart' show PageFrame;
import 'package:serene_music/ui/mobile/you/profile_page.dart';
import 'package:serene_music/ui/mobile/you/recap_page.dart';
import 'package:serene_music/ui/mobile/you/settings_page.dart';
import 'package:serene_music/ui/mobile/you/stats_page.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart';

import '../../../tool/compare/harness.dart';
import 'mockup_a.dart';

/// A page inside the app shell: tint, mini player (Drift Line) and the nav on Profile.
Widget _inShell(Widget page) => SereneScaffold(
  tint: SereneColors.ground,
  body: page,
  miniPlayer: const MiniPlayer(title: 'Drift Line', artist: 'Mara Ellis', progress: 0.377),
  nav: SereneNavBar(index: 3, onChanged: (_) {}),
);

Widget _scope(Widget child) => ProviderScope(overrides: mockupOverrides(), child: child);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  StaggerIn.enabled = false;
  compareTest('01-profile', () => _scope(_inShell(const PageFrame(child: ProfilePage()))), mockup: '01-profile');
  compareTest('01-settings', () => _scope(const SettingsPage()), mockup: '01-settings');
  compareTest('03-stats', () => _scope(_inShell(const StatsPage())), mockup: '03-stats');
  compareTest('03-recap-2026', () => _scope(const RecapPage(year: 2026)), mockup: '03-recap-2026');
}
