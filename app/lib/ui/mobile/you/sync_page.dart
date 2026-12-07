// ignore_for_file: use_build_context_synchronously
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'account_sheet.dart';
import 'data_parts.dart';
import 'sync_capsule.dart';
import 'sync_restore_page.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

String describeRestore(api.RestoreReport r) {
  final rows = r.tables.fold<int>(0, (a, t) => a + t.rows);
  return 'Restored $rows items${r.pluginsReinstalled > 0 ? ', ${r.pluginsReinstalled} plugins' : ''}${r.pluginsFailed.isEmpty ? '' : ', ${r.pluginsFailed.length} plugins failed'}';
}

/// "Sun 6 Dec 2026".
String weekdayDate(int ms) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  return '${days[DateTime.fromMillisecondsSinceEpoch(ms).weekday - 1]} ${formatDate(ms)}';
}

void refreshSync(WidgetRef ref) {
  ref.invalidate(syncStatusProvider);
  ref.invalidate(authSessionProvider);
  ref.invalidate(weeklyBackupsProvider);
  ref.invalidate(snapshotsProvider);
  ref.invalidate(devicesProvider);
}

/// Sync and restore: live state, what syncs, weekly backups, export and
/// restore on a new device. Less-used actions sit under "More",
/// below the first screen.
class SyncPage extends ConsumerStatefulWidget {
  const SyncPage({super.key});
  @override
  ConsumerState<SyncPage> createState() => _SyncPageState();
}

class _SyncPageState extends ConsumerState<SyncPage> {
  bool _syncing = false;

  YouBackend get _b => ref.read(youBackendProvider);

  Future<void> _syncNow() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    await guarded(context, () async {
      final r = await _b.syncNow();
      if (mounted) toast(context, 'Sent ${r.uploaded}, received ${r.downloaded}');
    });
    if (mounted) setState(() => _syncing = false);
    refreshSync(ref);
  }

  String _line(api.SyncStatus? s, List<api.Device> devices, String? thisDevice, {required bool signedIn}) {
    final parts = <String>[];
    if (s?.lastSyncedAt != null) {
      final last = ([...devices]..sort((a, b) => b.lastSeenAt.compareTo(a.lastSeenAt))).firstOrNull;
      final on = last == null ? '' : ' on ${last.id == thisDevice ? 'this phone' : last.name}';
      parts.add('Last change ${clockText(s!.lastSyncedAt!.toInt())}$on');
    }
    if ((s?.pendingChanges ?? 0) > 0) parts.add(signedIn ? '${s!.pendingChanges} waiting to upload' : 'Ready to back up when you sign in');
    if (s?.lastError != null) parts.add(plainError(s!.lastError!));
    return parts.isEmpty ? 'Nothing waiting' : parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(syncStatusProvider).value;
    final session = ref.watch(authSessionProvider).value;
    final snaps = ref.watch(weeklyBackupsProvider);
    final devices = ref.watch(devicesProvider).value ?? const <api.Device>[];
    final thisDevice = ref.watch(deviceInfoProvider).value?.deviceId;
    final sync = ref.watch(builtInSyncProvider);

    return DataFrame(
      title: 'Sync and restore',
      children: [
        SizedBox(height: dp(36)),
        if (!sync) const SyncOffNote(),
        if (sync) SyncCapsule(status: status, line: _line(status, devices, thisDevice, signedIn: session != null), large: true, onTap: session == null ? () => _signInSheet(false) : _syncNow),
        if (sync && session == null) ...[
          SizedBox(height: dp(24)),
          Row(children: [
            Expanded(child: PrimaryButton(label: 'Sign in', onPressed: () => _signInSheet(false))),
            SizedBox(width: dp(16)),
            Expanded(child: SecondaryButton(label: 'Create account', onPressed: () => _signInSheet(true))),
          ]),
        ],
        if (sync) const DataLabel('What syncs'),
        if (sync) const DataGroup(children: [
          DataItem(leading: DataIcon(SereneIcons.sync), title: 'Everywhere', subtitle: 'Library, playlists, history, sources, provider priority, edits, settings, where you left off'),
          DataItem(leading: DataIcon(SereneIcons.phone), title: 'Only this phone', subtitle: 'Downloads, smart download rules, music folders, alarms'),
        ]),
        const DataLabel('Weekly backups'),
        snaps.when(
          data: (list) => list.isEmpty
              ? _emptyBackups(session != null)
              : Column(children: [
                  for (var i = 0; i < list.length; i++) ...[
                    if (i > 0) SizedBox(height: dp(14)),
                    _backup(list[i], latest: i == 0),
                  ],
                ]),
          // The provider gives up after 4 seconds, so this never sits there for long.
          loading: () => const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]),
          error: (_, _) => _emptyBackups(session != null),
        ),
        SizedBox(height: dp(36)),
        DataPillButton(label: 'Export backup file', icon: SereneIcons.upload, onTap: _export),
        SizedBox(height: dp(20)),
        if (sync) DataPillButton(label: 'Restore on a new device', icon: SereneIcons.refresh, primary: true, onTap: () => pushYou<void>(context, const RestoreNewDevicePage())),
        const DataLabel('More'),
        DataGroup(children: [
          if (sync) DataItem(leading: const DataIcon(SereneIcons.sync), title: _syncing ? 'Syncing...' : 'Sync now', onTap: _syncNow),
          DataItem(
            leading: const DataIcon(SereneIcons.camera),
            title: 'Make a backup now',
            onTap: () async {
              await guarded(context, _b.snapshotNow, done: 'Backup made');
              refreshSync(ref);
            },
          ),
          DataItem(leading: const DataIcon(SereneIcons.importTray), title: 'Import backup file', onTap: _import),
          if (sync) DataItem(leading: const DataIcon(SereneIcons.refresh), title: 'Restore everything', chevron: true, onTap: () => pushYou<void>(context, const RestoreNewDevicePage())),
          if (sync && session != null)
            DataItem(
              leading: const DataIcon(SereneIcons.logout),
              title: 'Sign out',
              subtitle: session.email,
              onTap: () async {
                await guarded(context, _b.signOut, done: 'Signed out');
                refreshSync(ref);
              },
            ),
        ]),
      ],
    );
  }

  /// One calm line instead of a loader or an error when there is nothing to show.
  Widget _emptyBackups(bool signedIn) => Container(
    key: const Key('noBackups'),
    height: dp(110),
    padding: EdgeInsets.symmetric(horizontal: dp(40)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
    child: Row(children: [
      SereneIcon(SereneIcons.clock, size: dp(40), color: SereneColors.ink2),
      SizedBox(width: dp(24)),
      Expanded(child: Text(signedIn ? 'No backups yet' : 'Sign in to see your backups', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
    ]),
  );

  Widget _backup(api.SnapshotInfo s, {required bool latest}) {
    final date = weekdayDate(s.createdAt.toInt());
    return Container(
      height: dp(110),
      padding: EdgeInsets.only(left: dp(40), right: dp(24)),
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
      child: Row(children: [
        SereneIcon(SereneIcons.clock, size: dp(40), color: SereneColors.ink2),
        SizedBox(width: dp(24)),
        Expanded(child: Text(date, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row)),
        if (latest) ...[const DataTag('Latest'), SizedBox(width: dp(24))],
        DataTag('Roll back', tone: DataTagTone.ghost, onTap: () async {
          if (!await confirmSheet(context, 'Roll back?', 'This replaces what is on this phone with the $date backup.', 'Roll back')) return;
          if (!mounted) return;
          await guarded(context, () async => toast(context, describeRestore(await _b.restoreSnapshot(s.id))));
          refreshSync(ref);
        }),
      ]),
    );
  }

  Future<void> _export() => guarded(context, () async {
    final path = await _b.backupPath();
    await _b.exportBackup(path);
    if (mounted) toast(context, 'Saved to $path');
  });

  Future<void> _import() async {
    if (!await confirmSheet(context, 'Import backup?', 'This replaces what is on this phone with the backup file.', 'Import')) return;
    if (!mounted) return;
    await guarded(context, () async {
      final path = await _b.backupPath();
      toast(context, describeRestore(await _b.importBackup(path)));
    });
    refreshSync(ref);
  }

  void _signInSheet(bool create) => showAccountSheet(context, ref, session: null, create: create);
}
