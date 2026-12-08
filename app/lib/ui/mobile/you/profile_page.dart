import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/private_session_provider.dart';
import '../../../design/design.dart';
import 'account_sheet.dart';
import 'activity_page.dart';
import 'data_parts.dart' as parts;
import 'device_types.dart';
import 'edit_profile.dart';
import 'update_card.dart';
import 'recap_page.dart';
import 'you_common.dart';
import 'settings_page.dart';
import 'stats_page.dart';
import 'stats_widgets.dart';
import 'sync_page.dart' show refreshSync;
import 'you_backend.dart' show youBackendProvider;
import 'you_providers.dart';

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// The Profile tab body: who this phone is, sync state, all-time time and two
/// shortcuts (Stats, Recap). The shell supplies the frame, mini player and nav.
class ProfilePage extends ConsumerStatefulWidget {
  const ProfilePage({super.key});

  @override
  ConsumerState<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends ConsumerState<ProfilePage> {
  /// The all-time total scans the whole history, so it is not asked for while this tab is
  /// hidden (the shell builds every tab at launch) or before the first frame. Once the tab
  /// has been in front it stays on, so the number keeps up with new plays.
  bool _wantStats = false;
  bool _frameDone = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _frameDone = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(syncStatusProvider).value;
    final session = ref.watch(authSessionProvider).value;
    final devices = ref.watch(devicesProvider).value ?? const <api.Device>[];
    // Reading TickerMode here makes this rebuild when the tab is shown or hidden.
    if (_frameDone && TickerMode.valuesOf(context).enabled) _wantStats = true;
    final all = _wantStats ? ref.watch(statsProvider(api.StatsPeriodKind.allTime)) : null;
    final profile = ref.watch(profileProvider).value;
    final name = profile?.displayName ?? 'Phone';
    final year = DateTime.now().year;
    void openAccount() => showAccountSheet(context, ref, session: session);
    void openEdit() => showEditProfile(context);
    final priv = ref.watch(privateSessionProvider).value ?? false;
    // All your phones together: the earliest any of them was seen.
    final first = devices.isEmpty ? null : devices.map((d) => d.firstSeenAt.toInt()).reduce((a, b) => a < b ? a : b);
    final since = first == null ? null : DateTime.fromMillisecondsSinceEpoch(first);
    final line = since != null ? 'Since ${_months[since.month - 1]} ${since.year}' : 'On this phone';

    // The settings video: devices, listening time and shortcuts rise in y +40, 60 ms apart.
    Widget rise(int i, Widget w) => StaggerIn(index: i, delay: SereneMotion.stagger, offset: const Offset(0, 40), child: w);

    return ListView(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(40), SereneSpace.gutter, dp(40)),
      children: [
        Row(children: [
          Expanded(
            child: parts.PressDip(
              key: const Key('profileCard'),
              scale: 0.98,
              onTap: openEdit,
              child: Row(children: [
          ProfileAvatar(initial: profileInitial(profile?.displayName), path: profile?.avatarPath),
          SizedBox(width: dp(36)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, key: const Key('profileName'), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.title),
              SizedBox(height: dp(8)),
              // Short on purpose; if it ever runs long it wraps to a second line, never "...".
              Text(line, key: const Key('profileSince'), maxLines: 2, overflow: TextOverflow.visible, style: SereneType.meta),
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
        SizedBox(height: dp(30)),
        const UpdateCard(),
        SizedBox(height: dp(44)),
        rise(0, _SyncPill(status: status, session: session, onOpenAccount: openAccount)),
        SizedBox(height: dp(28)),
        rise(1, _AllTime(all: all, devices: devices)),
        SizedBox(height: dp(32)),
        rise(
          2,
          SettingsGroup(children: [
            NavRow(
              key: const Key('activityRow'),
              grouped: true,
              icon: SereneIcons.clock,
              title: 'My activity',
              subtitle: 'Top artists this month',
              onTap: () => pushYou<void>(context, const ActivityPage(), inTab: true),
            ),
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

/// The three things the sync pill says (plus the signed-out entry).
enum SyncPillState { signedOut, syncing, synced, waiting, failed }

SyncPillState syncPillState(api.SyncStatus? s, api.AuthSession? session, {bool retrying = false}) {
  if (retrying) return SyncPillState.syncing;
  if (session == null || s?.phase == api.SyncPhase.signedOut || s?.phase == api.SyncPhase.notConfigured) return SyncPillState.signedOut;
  if ((s?.failedChanges ?? 0) > 0) return SyncPillState.waiting;
  return switch (s?.phase) {
    api.SyncPhase.upToDate => SyncPillState.synced,
    api.SyncPhase.syncing || null => SyncPillState.syncing,
    _ => SyncPillState.failed,
  };
}

/// The one sync line on Profile: no device list (that lives in Settings > Sync).
String syncPillText(SyncPillState st, api.SyncStatus? s, {DateTime? now}) => switch (st) {
  SyncPillState.signedOut => 'Sign in to sync',
  SyncPillState.syncing => 'Syncing…',
  SyncPillState.synced => s?.lastSyncedAt == null ? 'Synced' : 'Synced · ${timeAgo(s!.lastSyncedAt!.toInt(), now: now)}',
  SyncPillState.waiting => syncWaitingText(s!.failedChanges),
  SyncPillState.failed => 'Not synced · tap to retry',
};

class _SyncPill extends ConsumerStatefulWidget {
  const _SyncPill({required this.status, required this.session, required this.onOpenAccount});
  final api.SyncStatus? status;
  final api.AuthSession? session;
  final VoidCallback onOpenAccount;
  @override
  ConsumerState<_SyncPill> createState() => _SyncPillState();
}

class _SyncPillState extends ConsumerState<_SyncPill> {
  bool _retrying = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Keeps "Synced · 5 min ago" moving between sync events.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      await ref.read(youBackendProvider).syncNow();
    } catch (_) {
      // The status below says "Not synced" again; the Sync page has the details.
    }
    if (mounted) setState(() => _retrying = false);
    refreshSync(ref);
  }

  @override
  Widget build(BuildContext context) {
    final st = syncPillState(widget.status, widget.session, retrying: _retrying);
    final health = switch (st) {
      SyncPillState.synced || SyncPillState.syncing => SourceHealth.ok,
      SyncPillState.failed => SourceHealth.down,
      SyncPillState.signedOut || SyncPillState.waiting => SourceHealth.slow,
    };
    final text = syncPillText(st, widget.status);
    return parts.PressDip(
      key: const Key('syncRow'),
      onTap: st == SyncPillState.failed || st == SyncPillState.waiting ? _retry : widget.onOpenAccount,
      scale: 0.98,
      child: Container(
        height: SereneFit.realDp(context, SereneSizes.pillButton),
        padding: EdgeInsets.symmetric(horizontal: dp(44)),
        decoration: const BoxDecoration(color: SereneColors.surface, borderRadius: SereneRadii.pill),
        child: Row(children: [
          StatusDot(st == SyncPillState.waiting ? SereneColors.ink2 : healthColor(health)),
          SizedBox(width: dp(20)),
          Expanded(child: SereneFitLabel(text, key: const Key('syncPillText'), textAlign: TextAlign.start, style: SereneType.rowStrong.copyWith(fontSize: dp(30)))),
        ]),
      ),
    );
  }
}

class _AllTime extends StatelessWidget {
  const _AllTime({required this.all, required this.devices});
  final List<api.Device> devices;
  /// Null while the numbers are not asked for yet (shows the same-size placeholder).
  final AsyncValue<api.StatsSummary>? all;
  @override
  Widget build(BuildContext context) {
    final s = all?.value;
    // One total; a line underneath only when more than one kind of device listened (phones are one).
    final split = s == null ? null : typeBreakdownText(s.totals.perDevice, devices);
    return ListeningCapsule(
      key: const Key('allTime'),
      label: 'All time',
      value: s?.totals.total.text ?? '...',
      caption: split,
      streakDays: s?.streaks.currentDays,
    );
  }
}

/// "3 changes waiting": the calm words when some changes could not be sent.
String syncWaitingText(int n) => n == 1 ? '1 change waiting' : '$n changes waiting';

/// True when changes are stuck: the header and pill stop saying "synced".
bool syncWaiting(api.SyncStatus? s) =>
    (s?.failedChanges ?? 0) > 0 && s?.phase != api.SyncPhase.signedOut && s?.phase != api.SyncPhase.notConfigured;
