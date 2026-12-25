import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/private_session_provider.dart';
import '../../../design/design.dart';
import 'about_section.dart';
import 'crash_log_page.dart';
import 'data_parts.dart';
import 'hidden_page.dart';
import 'sync_capsule.dart';
import 'sync_page.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// Settings > Your data: the sync capsule, private session, hidden songs, crash
/// log and About. (Plugin keys live under each plugin; playlist import under Music sources.)
class YourDataPage extends ConsumerWidget {
  const YourDataPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(syncStatusProvider).value;
    final sync = ref.watch(builtInSyncProvider);
    final priv = ref.watch(privateSessionProvider).value ?? false;
    final hidden = ref.watch(hiddenItemsProvider).value;
    final version = ref.watch(appVersionProvider);
    void open(Widget p) => pushYou<void>(context, p);
    return DataFrame(
      title: 'Your data',
      children: [
        const DataLabel('Sync', top: 40),
        if (!sync) DataGroup(children: [DataItem(key: const Key('backupsRow'), leading: const DataIcon(SereneIcons.sync), title: 'Backups', subtitle: syncOffLine, chevron: true, onTap: () => open(const SyncPage()))]) else SereneHintTarget(id: 'sync', enabled: status != null && status.signedInAs == null, text: 'Sign in to keep your library the same on every phone.', child: SyncCapsule(key: const Key('syncCapsule'), status: status, line: 'Sync and restore · backups', chevron: true, onTap: () => open(const SyncPage()))),
        const DataLabel('Privacy'),
        DataGroup(children: [
          DataItem(
            leading: const DataIcon(SereneIcons.eyeOff),
            title: 'Private session',
            subtitle: 'What you play now stays out of history, stats and mixes',
            trailing: SereneSwitch(value: priv, onChanged: (v) => guarded(context, () => ref.read(privateSessionProvider.notifier).set(v))),
            onTap: () => guarded(context, () => ref.read(privateSessionProvider.notifier).set(!priv)),
          ),
          DataItem(
            leading: const DataIcon(SereneIcons.block),
            title: 'Hidden',
            subtitle: 'Songs and artists you hid',
            trailing: Text('${hidden?.length ?? 0}', style: SereneType.meta),
            chevron: true,
            onTap: () => open(const HiddenPage()),
          ),
        ]),
        const DataLabel('This app'),
        DataGroup(children: [
          DataItem(leading: const DataIcon(SereneIcons.document), title: 'Crash log', subtitle: 'Stays on this $deviceWord', chevron: true, onTap: () => open(const CrashLogPage())),
          DataItem(leading: const DataIcon(SereneIcons.info), title: 'About Serene', subtitle: 'Version $version', chevron: true, onTap: () => open(const AboutPage())),
        ]),
        if (sync) const DataNote(icon: SereneIcons.lock, text: 'Your library syncs to your private Serene space. There are no ads and no tracking.'),
      ],
    );
  }
}

/// Used by tests and other pages: a short "N hidden" text.
String hiddenCount(List<api.HiddenItem>? h) => '${h?.length ?? 0} hidden';
