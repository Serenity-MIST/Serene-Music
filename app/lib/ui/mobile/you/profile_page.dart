import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/private_session_provider.dart';
import '../../../design/design.dart';
import '../../../diagnostics/update_check.dart';
import 'account_sheet.dart';
import 'data_parts.dart' as parts;
import 'update_providers.dart';
import 'recap_page.dart';
import 'you_common.dart';
import 'settings_page.dart';
import 'stats_page.dart';
import 'stats_widgets.dart';
import 'sync_page.dart' show refreshSync;
import 'you_providers.dart';

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

/// The Profile tab body: who this phone is, sync state, all-time time and two
/// shortcuts (Stats, Recap). The shell supplies the frame, mini player and nav.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  @override
  void initState() {
    super.initState();
    // A sign-in link that finished before this page existed (cold start): show it once.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final r = ref.read(takeSignInLinkResultProvider)();
      if (r != null) _showLinkResult(r);
    });
  }

  /// A serene://auth sign-in link finished: refresh the account and say so.
  void _showLinkResult(String r) {
    if (r == 'signedIn') {
      refreshSync(ref);
      toast(context, "You're signed in.");
    } else {
      toast(context, r);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<String>>(signInLinkResultsProvider, (_, next) {
      final r = next.value;
      if (r != null) _showLinkResult(r);
    });
    final info = ref.watch(deviceInfoProvider).value;
    final status = ref.watch(syncStatusProvider).value;
    final session = ref.watch(authSessionProvider).value;
    final devices = ref.watch(devicesProvider).value ?? const <api.Device>[];
    final all = ref.watch(statsProvider(api.StatsPeriodKind.allTime));
    final account = session?.email;
    final name = account ?? info?.deviceName ?? 'Your name';
    final year = DateTime.now().year;
    void openAccount() => showAccountSheet(context, ref, session: session);
    final priv = ref.watch(privateSessionProvider).value ?? false;
    final update = ref.watch(updateProvider);
    final mine = devices.where((d) => d.id == info?.deviceId).firstOrNull;
    final since = mine == null ? null : DateTime.fromMillisecondsSinceEpoch(mine.firstSeenAt.toInt());
    final line = since != null
        ? 'Listening since ${_months[since.month - 1]} ${since.year}'
        : (status?.signedInAs ?? 'Listening on this phone');

    // The settings video: devices, listening time and shortcuts rise in y +40, 60 ms apart.
    Widget rise(int i, Widget w) => StaggerIn(index: i, delay: const Duration(milliseconds: 50), offset: const Offset(0, 40), child: w);

    return ListView(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(40), SereneSpace.gutter, dp(40)),
      children: [
        Row(children: [
          Expanded(
            child: parts.PressDip(
              key: const Key('profileCard'),
              scale: 0.98,
              onTap: openAccount,
              child: Row(children: [
          AvatarRing(initial: (name.isEmpty || name == 'Your name') ? 'S' : name.substring(0, 1).toUpperCase()),
          SizedBox(width: dp(36)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, key: const Key('profileName'), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.title),
              SizedBox(height: dp(8)),
              Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
              if (session != null) ...[SizedBox(height: dp(8)), const SereneTag('Signed in', key: Key('signedInPill'), icon: SereneIcons.check, tone: TagTone.outline)],
              if (priv) ...[SizedBox(height: dp(8)), const SereneTag('Private session', key: Key('privatePill'), icon: SereneIcons.eyeOff, tone: TagTone.outline)],
            ]),
          ),
              ]),
            ),
          ),
          PressDip(
            scale: 0.9,
            child: IconCircleButton(
              icon: SereneIcons.settings,
              tooltip: 'Settings',
              onPressed: () => pushYou<void>(context, const SettingsPage()),
            ),
          ),
        ]),
        if (update is UpdateAvailable) ...[
          SizedBox(height: dp(30)),
          Align(
            alignment: Alignment.centerLeft,
            child: SereneTag(
              'Update available: ',
              key: const Key('updatePill'),
              icon: SereneIcons.importTray,
              tone: TagTone.amber,
              onTap: () => ref.read(urlOpenerProvider)(Uri.parse(update.htmlUrl)),
            ),
          ),
        ],
        SizedBox(height: dp(44)),
        rise(0, parts.PressDip(onTap: openAccount, scale: 0.98, child: _SyncRow(info: info, status: status, devices: devices))),
        SizedBox(height: dp(28)),
        rise(1, _AllTime(all: all)),
        SizedBox(height: dp(32)),
        rise(
          2,
          SettingsGroup(children: [
            NavRow(
              grouped: true,
              icon: SereneIcons.barChart,
              title: 'Stats',
              onTap: () => pushYou<void>(context, const StatsPage(), inTab: true),
            ),
            NavRow(
              grouped: true,
              icon: SereneIcons.star,
              title: 'Recap $year',
              subtitle: 'Your year in music',
              onTap: () => pushYou<void>(context, RecapPage(year: year), inTab: true),
            ),
          ]),
        ),
      ],
    );
  }
}

String syncPhaseText(api.SyncStatus? s) {
  if (s == null) return 'Checking';
  return switch (s.phase) {
    api.SyncPhase.notConfigured => 'Not set up',
    api.SyncPhase.signedOut => 'Signed out',
    api.SyncPhase.syncing => 'Syncing',
    api.SyncPhase.upToDate => 'Synced now',
    api.SyncPhase.offline => 'Offline',
    api.SyncPhase.error => 'Sync problem',
  };
}

SourceHealth syncHealth(api.SyncStatus? s) => switch (s?.phase) {
  api.SyncPhase.upToDate || api.SyncPhase.syncing => SourceHealth.ok,
  api.SyncPhase.offline || api.SyncPhase.signedOut || api.SyncPhase.notConfigured || null => SourceHealth.slow,
  api.SyncPhase.error => SourceHealth.down,
};

Color healthColor(SourceHealth h) => switch (h) {
  SourceHealth.ok => SereneColors.ok,
  SourceHealth.slow => SereneColors.warn,
  SourceHealth.down => SereneColors.bad,
};

class _SyncRow extends StatelessWidget {
  const _SyncRow({required this.info, required this.status, required this.devices});
  final api.DeviceInfo? info;
  final api.SyncStatus? status;
  final List<api.Device> devices;

  @override
  Widget build(BuildContext context) {
    final others = devices.where((d) => d.id != info?.deviceId).toList();
    Widget pill(String name, SereneIconData icon, String line, SourceHealth h) => Expanded(
      child: Container(
        height: dp(120),
        padding: EdgeInsets.symmetric(horizontal: dp(36)),
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
        child: Row(children: [
          SereneIcon(icon, size: dp(44), color: SereneColors.ink),
          SizedBox(width: dp(20)),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.rowStrong.copyWith(fontSize: dp(30))),
              Row(children: [
                StatusDot(healthColor(h)),
                SizedBox(width: dp(9)),
                Flexible(child: Text(line, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.copyWith(fontSize: dp(28)))),
              ]),
            ]),
          ),
        ]),
      ),
    );
    return Row(key: const Key('syncRow'), children: [
      pill('This phone', SereneIcons.phone, syncPhaseText(status), syncHealth(status)),
      if (others.isNotEmpty) ...[
        SizedBox(width: dp(20)),
        pill(
          others.first.name,
          others.first.platform == api.DevicePlatform.android ? SereneIcons.phone : SereneIcons.desktop,
          timeAgo(others.first.lastSeenAt.toInt()),
          SourceHealth.ok,
        ),
      ],
    ]);
  }
}

class _AllTime extends StatelessWidget {
  const _AllTime({required this.all});
  final AsyncValue<api.StatsSummary> all;
  @override
  Widget build(BuildContext context) {
    final s = all.value;
    final split = s == null ? '' : s.totals.perDevice.map((d) => '${d.deviceName} ${d.time.text}').join(' · ');
    return ListeningCapsule(
      key: const Key('allTime'),
      label: 'All time',
      value: s?.totals.total.text ?? '...',
      caption: split.isEmpty ? null : split,
      streakDays: s?.streaks.currentDays,
    );
  }
}
