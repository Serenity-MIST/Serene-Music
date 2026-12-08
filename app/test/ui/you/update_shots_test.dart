// Renders the update card and the About update row with made-up data at 360 dp, normal
// and 1.3x text, and copies the pictures to plans/phone-shots/updates-030/ for looking at.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:serene_music/diagnostics/app_version.dart' show runningVersionProvider;
import 'package:serene_music/diagnostics/update_check.dart';
import 'package:serene_music/ui/mobile/you/about_section.dart';
import 'package:serene_music/ui/mobile/you/update_card.dart';
import 'package:serene_music/ui/mobile/you/update_install.dart';
import 'package:serene_music/ui/mobile/you/update_providers.dart';
import 'package:serene_music/ui/mobile/you/you_common.dart' show StaggerIn;

import '../../../tool/compare/harness.dart' show screensDir;
import 'fakes.dart';
import 'render360.dart';

const _notes = 'A calmer queue, quicker start and a fix for the alarm sometimes ringing late.\n- Lyrics scroll smoothly\n- Fewer pauses on slow networks\n- Small fixes to sync';

class _FixedUpdate extends UpdateNotifier {
  @override
  UpdateResult? build() => const UpdateAvailable(version: '0.3.0', notes: _notes, htmlUrl: 'https://example.test/r');
}

class _FixedInstall extends UpdateInstallNotifier {
  _FixedInstall(this.fixed);
  final InstallState fixed;
  @override
  InstallState build() => fixed;
}

Widget _screen(Widget child, InstallState st) => ProviderScope(
  overrides: [
    ...hostOverrides(FakeBackend()),
    runningVersionProvider.overrideWith((ref) async => '0.2.0'),
    updateProvider.overrideWith(_FixedUpdate.new),
    updateInstallProvider.overrideWith(() => _FixedInstall(st)),
  ],
  child: Scaffold(body: SafeArea(child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child))),
);

void _save(String name) {
  final dest = Directory('../plans/phone-shots/updates-030')..createSync(recursive: true);
  File('$screensDir/$name.png').copySync('${dest.path}/$name.png');
}

void main() {
  StaggerIn.enabled = false;
  final states = <String, InstallState>{
    'available': const InstallIdle(),
    'downloading-42': const InstallDownloading(12400000, 29500000),
    'failed': const InstallFailed('No connection. Check your internet and try again'),
  };
  for (final scale in [1.0, 1.3]) {
    final tag = scale == 1.0 ? '' : '-1.3x';
    for (final e in states.entries) {
      testWidgets('render update card ${e.key} $scale', (t) async {
        await render360(t, 'update-card-${e.key}$tag', _screen(const UpdateCard(), e.value), height: 900, textScale: scale);
        _save('update-card-${e.key}$tag');
      });
    }
    testWidgets('render about row with an update $scale', (t) async {
      await render360(t, 'update-about$tag', _screen(const AboutSection(), const InstallDownloading(12400000, 29500000)), height: 1000, textScale: scale);
      _save('update-about$tag');
    });
    testWidgets('render about row update available $scale', (t) async {
      await render360(t, 'update-about-available$tag', _screen(const AboutSection(), const InstallIdle()), height: 1000, textScale: scale);
      _save('update-about-available$tag');
    });
  }
}
