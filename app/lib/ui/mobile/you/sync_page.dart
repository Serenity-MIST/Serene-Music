// ignore_for_file: use_build_context_synchronously
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'account_sheet.dart';
import 'data_parts.dart';
import 'sync_capsule.dart';
import 'sync_restore_page.dart';
import 'library_arriving.dart';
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

/// "Tue 8 Dec, 14:05" (24 hour clock, local time), so two backups on one day differ.
String weekdayDateTime(int ms) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}, ${two(d.hour)}:${two(d.minute)}';
}

void refreshSync(ProviderContainer all) {
  all.invalidate(syncStatusProvider);
  all.invalidate(authSessionProvider);
  all.invalidate(weeklyBackupsProvider);
  all.invalidate(snapshotsProvider);
  all.invalidate(devicesProvider);
}

/// Sync and restore: live state, what syncs, backups, export and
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
    final all = providersOf(context);
    await guarded(context, () async {
      final r = await _b.syncNow();
      if (mounted) showSereneMessage(context, 'Sent ${r.uploaded}, received ${r.downloaded}');
    });
    if (mounted) setState(() => _syncing = false);
    refreshSync(all);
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
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        if (!sync) const SyncOffNote(),
        if (sync) SyncCapsule(status: status, line: _line(status, devices, thisDevice, signedIn: session != null), large: true, onTap: session == null ? () => _signInSheet(false) : _syncNow),
        if (sync) LibraryArrivingLine(padding: EdgeInsets.only(top: SereneFit.realDp(context, SereneSizes.gapInside))),
        if (sync && session != null && (status?.failedChanges ?? 0) > 0) _FailedLine(count: status!.failedChanges, onRetry: _syncNow),
        if (sync && session == null) ...[
          SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
          Row(children: [
            Expanded(child: PrimaryButton(label: 'Sign in', onPressed: () => _signInSheet(false))),
            SizedBox(width: SereneFit.realDp(context, SereneSizes.gapInside)),
            Expanded(child: SecondaryButton(label: 'Create account', onPressed: () => _signInSheet(true))),
          ]),
        ],
        if (sync) const DataLabel('What syncs'),
        if (sync) const DataGroup(children: [
          DataItem(leading: DataIcon(SereneIcons.sync), title: 'Everywhere', subtitle: 'Library, playlists, history, sources, provider priority, edits, settings, where you left off'),
          DataItem(leading: DataIcon(SereneIcons.phone), title: 'Only this $deviceWord', subtitle: 'Downloads, smart download rules, music folders, alarms'),
        ]),
        const DataLabel('Backups'),
        snaps.when(
          skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
          data: (list) => list.isEmpty
              ? _emptyBackups(session != null)
              : Column(children: [
                  for (var i = 0; i < list.length; i++) ...[
                    if (i > 0) SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
                    _backup(list[i], latest: i == 0),
                  ],
                ]),
          // The provider gives up after 4 seconds, so this never sits there for long.
          loading: () => const Column(children: [SkeletonRow(), SkeletonRow(opacity: 0.75)]),
          error: (_, _) => _emptyBackups(session != null),
        ),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapSectionTop)),
        DataPillButton(label: 'Export backup file', icon: SereneIcons.upload, onTap: _export),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        if (sync) DataPillButton(label: 'Restore on a new device', icon: SereneIcons.refresh, primary: true, onTap: () => pushYou<void>(context, const RestoreNewDevicePage())),
        const DataLabel('More'),
        DataGroup(children: [
          if (sync) DataItem(leading: const DataIcon(SereneIcons.sync), title: _syncing ? 'Syncing...' : 'Sync now', onTap: _syncNow),
          DataItem(
            leading: const DataIcon(SereneIcons.camera),
            title: 'Make a backup now',
            onTap: () async {
              final all = providersOf(context);
              await guarded(context, _b.snapshotNow, done: 'Backup made');
              refreshSync(all);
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
                final all = providersOf(context);
                await guarded(context, _b.signOut, done: 'Signed out');
                refreshSync(all);
              },
            ),
        ]),
      ],
    );
  }

  /// One calm line instead of a loader or an error when there is nothing to show.
  Widget _emptyBackups(bool signedIn) => Container(
    key: const Key('noBackups'),
    constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
    padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 20)),
    decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
    child: Row(children: [
      SereneIcon(SereneIcons.clock, size: SereneFit.realDp(context, SereneSizes.rowIcon), color: SereneColors.ink2),
      SizedBox(width: SereneFit.realDp(context, 14)),
      Expanded(child: Text(signedIn ? 'No backups yet' : 'Sign in to see your backups', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
    ]),
  );

  Widget _backup(api.SnapshotInfo s, {required bool latest}) {
    final date = weekdayDateTime(s.createdAt.toInt());
    return Container(
      constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
      padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 20), SereneFit.realDp(context, 8), SereneFit.realDp(context, 12), SereneFit.realDp(context, 8)),
      decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
      child: Row(children: [
        SereneIcon(SereneIcons.clock, size: SereneFit.realDp(context, SereneSizes.rowIcon), color: SereneColors.ink2),
        SizedBox(width: SereneFit.realDp(context, 14)),
        Expanded(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(date, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            if (latest) Text('Latest', style: SereneType.meta),
          ]),
        ),
        SizedBox(width: SereneFit.realDp(context, SereneSizes.gapInside)),
        DataTag('Roll back', tone: DataTagTone.ghost, onTap: () async {
          if (!await confirmSheet(context, 'Roll back?', 'This replaces what is on this $deviceWord with the $date backup.', 'Roll back')) return;
          if (!mounted) return;
          final all = providersOf(context);
          await guarded(context, () async {
            final r = await _b.restoreSnapshot(s.id);
            if (mounted) showSereneMessage(context, describeRestore(r));
          });
          refreshSync(all);
        }),
      ]),
    );
  }

  Future<void> _export() => guarded(context, () async {
    final path = await _b.backupPath();
    await _b.exportBackup(path);
    if (mounted) showSereneMessage(context, 'Saved to $path');
  });

  Future<void> _import() async {
    if (!await confirmSheet(context, 'Import backup?', 'This replaces what is on this $deviceWord with the backup file.', 'Import')) return;
    if (!mounted) return;
    final all = providersOf(context);
    await guarded(context, () async {
      final r = await _b.importBackup(await _b.backupPath());
      if (mounted) showSereneMessage(context, describeRestore(r));
    });
    refreshSync(all);
  }

  void _signInSheet(bool create) => showAccountSheet(context, ref, session: null, create: create);
}

/// "3 changes couldn't sync · Retry": calm, no red; Retry runs a sync.
class _FailedLine extends StatelessWidget {
  const _FailedLine({required this.count, required this.onRetry});
  final int count;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) => Padding(
    key: const Key('failedChangesLine'),
    padding: EdgeInsets.only(top: SereneFit.realDp(context, SereneSizes.gapInside), left: SereneFit.realDp(context, SereneSizes.gapGroup)),
    child: Row(children: [
      Flexible(child: Text(count == 1 ? "1 change couldn't sync ·" : "$count changes couldn't sync ·", style: SereneType.meta.copyWith(color: SereneColors.ink2))),
      SereneTextButton('Retry', tone: TextButtonTone.ink, onPressed: onRetry),
    ]),
  );
}
