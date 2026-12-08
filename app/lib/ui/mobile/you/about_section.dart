import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/design.dart';
import '../../../diagnostics/app_version.dart';
import '../../../diagnostics/update_check.dart';
import 'data_parts.dart';
import 'update_card.dart' show megabytesLine;
import 'update_install.dart';
import 'update_providers.dart';
import 'you_common.dart';

/// Your data and About read the version from here; tests and screenshots override it.
export '../../../diagnostics/app_version.dart' show appVersionProvider;

/// Your data > About Serene: a page holding [AboutSection].
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});
  @override
  Widget build(BuildContext context) => const DataFrame(title: 'About Serene', children: [AboutSection()]);
}

/// About content: app and core version, licence, update check and repo.
class AboutSection extends ConsumerStatefulWidget {
  const AboutSection({super.key});
  @override
  ConsumerState<AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends ConsumerState<AboutSection> with WidgetsBindingObserver {
  final _repo = TextEditingController();
  bool _filled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _repo.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) ref.read(updateInstallProvider.notifier).resumed();
  }

  /// The row's second line: the update's progress while installing, else the check result.
  String _status(UpdateResult? r, InstallState st) {
    if (r is UpdateChecking) return 'Checking...';
    if (r is UpdateAvailable) {
      return switch (st) {
        InstallPreparing() => 'Getting ready...',
        InstallDownloading() => st.fraction == null
            ? 'Downloading · ${megabytesLine(st.received, st.total)}'
            : 'Downloading ${(st.fraction! * 100).floor()}% · ${megabytesLine(st.received, st.total)}',
        InstallVerifying() => 'Checking the file...',
        InstallNeedsPermission() => 'Tap to allow installs, then come back here',
        InstallWaitingForSwitch() => 'Turn the switch on, then come back here',
        InstallHandedOff() => 'The installer is open. Confirm there to finish',
        InstallFailed() => '${st.message}. Tap to retry',
        InstallIdle() => 'Version ${r.version} is available · tap to install',
      };
    }
    if (r is UpdateUpToDate) return 'You are up to date';
    if (r is UpdateError) return 'Could not check: ${r.message}';
    return 'Tap to check';
  }

  VoidCallback? _tap(UpdateResult? r, InstallState st) {
    if (r is UpdateChecking) return null;
    if (r is! UpdateAvailable) return ref.read(updateProvider.notifier).check;
    final n = ref.read(updateInstallProvider.notifier);
    return switch (st) {
      InstallPreparing() || InstallDownloading() || InstallVerifying() || InstallWaitingForSwitch() => null,
      InstallNeedsPermission() => n.openSettings,
      _ => n.start,
    };
  }

  @override
  Widget build(BuildContext context) {
    final saved = ref.watch(updateRepoProvider);
    if (!_filled && saved.hasValue) {
      _filled = true;
      _repo.text = saved.value!;
    }
    final result = ref.watch(updateProvider);
    final inst = ref.watch(updateInstallProvider);
    final core = ref.watch(coreVersionProvider);
    final notifier = ref.read(updateProvider.notifier);
    Widget info(String title, String value) => NavRow(grouped: true, title: title, trailing: Text(value, style: SereneType.meta), chevron: false);

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettingsGroup(children: [
        NavRow(
          grouped: true,
          icon: SereneIcons.download,
          title: 'Check for updates',
          subtitle: _status(result, inst),
          chevron: false,
          onTap: _tap(result, inst),
        ),
        info('App version', ref.watch(appVersionProvider)),
        info('Core version', core.value ?? (core.hasError ? 'unknown' : '...')),
        info('Licence', 'MIT'),
      ]),
      SizedBox(height: dp(24)),
      Padding(
        padding: EdgeInsets.fromLTRB(dp(44), 0, 0, dp(14)),
        child: Text('Update source on GitHub (advanced)', style: SereneType.meta),
      ),
      Row(children: [
        Expanded(child: FormField2(controller: _repo, hint: defaultUpdateRepo, keyboard: TextInputType.url)),
        SizedBox(width: dp(16)),
        Padding(
          padding: EdgeInsets.only(bottom: dp(16)),
          child: RowPill('Save', onTap: () => guarded(context, () => notifier.saveRepo(_repo.text), done: 'Saved')),
        ),
      ]),
      const NoteLine('Serene looks for updates on GitHub about once a day. Leave this empty to use $defaultUpdateRepo, or type another owner/repo.'),
    ]);
  }
}
