import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../design/design.dart';
import '../../../diagnostics/app_version.dart';
import '../../../diagnostics/log_bundle.dart';
import '../../../diagnostics/update_check.dart';
import 'data_parts.dart';
import 'update_card.dart' show megabytesLine;
import 'update_install.dart';
import 'update_providers.dart';
import 'you_backend.dart' show youBackendProvider;
import 'you_common.dart';

/// Your data and About read the version from here; tests and screenshots override it.
export '../../../diagnostics/app_version.dart' show appVersionProvider;

/// Your data > About Serene: a page holding [AboutSection].
class AboutPage extends StatelessWidget {
  const AboutPage({super.key, this.highlight});

  /// Glows the row with this settings-search id ([shareLogsEntryId]) for a moment.
  final String? highlight;
  @override
  Widget build(BuildContext context) => DataFrame(title: 'About Serene', children: [if (isPc) const SizedBox(height: 20), AboutSection(highlight: highlight)]);
}

/// About content: app and core version, licence, update check.
class AboutSection extends ConsumerStatefulWidget {
  const AboutSection({super.key, this.highlight});
  final String? highlight;
  @override
  ConsumerState<AboutSection> createState() => _AboutSectionState();
}

class _AboutSectionState extends ConsumerState<AboutSection> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        InstallNeedsPermission() => '$tapWordFirst to allow installs, then come back here',
        InstallWaitingForSwitch() => 'Turn the switch on, then come back here',
        InstallHandedOff() => 'The installer is open. Confirm there to finish',
        InstallFailed() => '${st.message}. $tapWordFirst to retry',
        InstallIdle() => '${r.beta ? 'Beta' : 'Version'} ${r.version} is available · $tapWord to install',
      };
    }
    if (r is UpdateUpToDate) return 'You are up to date';
    if (r is UpdateError) return 'Could not check: ${r.message}';
    return isPc ? 'Look for a newer version' : 'Tap to check';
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
    final result = ref.watch(updateProvider);
    final inst = ref.watch(updateInstallProvider);
    final core = ref.watch(coreVersionProvider);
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
        ToggleRow(
          key: const Key('betaUpdates'),
          icon: SereneIcons.sparkles,
          title: 'Beta updates',
          subtitle: 'Get new versions early. They can have more bugs.',
          value: ref.watch(updateBetaProvider).value ?? false,
          onChanged: inst is InstallIdle || inst is InstallFailed ? (on) => guarded(context, () => ref.read(updateBetaProvider.notifier).set(on)) : null,
        ),
        info('App version', ref.watch(appVersionProvider)),
        info('Core version', core.value ?? (core.hasError ? 'unknown' : '...')),
        info('Licence', 'MIT'),
        ShareLogsRow(highlight: widget.highlight == shareLogsEntryId),
      ]),
    ]);
  }
}

/// The settings-search id of the Share logs row (the registry entry's id).
const shareLogsEntryId = 'about:Share logs';

/// "Share logs": builds one text file of the app's logs and opens the share sheet.
/// Nothing is sent unless the person picks where to send it.
class ShareLogsRow extends ConsumerStatefulWidget {
  const ShareLogsRow({super.key, this.highlight = false});
  final bool highlight;
  @override
  ConsumerState<ShareLogsRow> createState() => _ShareLogsRowState();
}

class _ShareLogsRowState extends ConsumerState<ShareLogsRow> {
  bool _busy = false;
  bool _lit = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.highlight) {
      _lit = true;
      _timer = Timer(SereneMotion.colour * 2, () {
        if (mounted) setState(() => _lit = false);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Not every phone has an app to share a file to (an emulator only offered
  /// Quick Share), so the same file can also be saved to a folder.
  Future<void> _make({required bool save}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await guarded(context, () async {
        final backend = ref.read(youBackendProvider);
        final shareFile = ref.read(shareLogFileProvider);
        final saveFile = ref.read(saveLogFileProvider);
        var core = 'unknown';
        try {
          core = backend.coreVersion();
        } catch (_) {}
        var sources = <String>[];
        try {
          sources = [
            for (final p in await backend.installedPlugins())
              '${p.name} ${p.version} (${p.id})${p.enabled ? '' : ' [off]'}${p.repoUrl == null ? '' : ' ${p.repoUrl}'}',
          ];
        } catch (_) {}
        final file = await buildLogBundle(
          appVersion: ref.read(appVersionProvider),
          coreVersion: core,
          sources: sources,
          device: await ref.read(logDeviceLineProvider)(),
          logsDir: ref.read(logsDirOverrideProvider),
          supportDir: ref.read(logSupportDirOverrideProvider),
          flush: ref.read(logFlushProvider),
          outDir: await ref.read(logBundleDirProvider)(),
        );
        if (!save) return shareFile(file);
        final saved = await saveFile(file);
        if (saved && mounted) showSereneMessage(context, 'Logs saved');
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: SereneMotion.medium,
        curve: SereneMotion.enter,
        decoration: BoxDecoration(color: _lit ? SereneColors.amber.withValues(alpha: 0.2) : const Color(0x00000000), borderRadius: SereneRadii.group),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          NavRow(
            key: const Key('shareLogsRow'),
            grouped: true,
            icon: SereneIcons.share,
            title: 'Share logs',
            subtitle: _busy ? 'Getting logs ready…' : "Send the app's logs to report a problem",
            chevron: false,
            onTap: _busy ? null : () => _make(save: false),
          ),
          NavRow(
            key: const Key('saveLogsRow'),
            grouped: true,
            icon: SereneIcons.download,
            title: 'Save logs to this $deviceWord',
            subtitle: 'Keep the file in Downloads or any folder',
            chevron: false,
            onTap: _busy ? null : () => _make(save: true),
          ),
        ]),
      );
}
