import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/private_session_provider.dart';
import '../../../design/design.dart';
import 'account_sheet.dart' show showAccountSheet;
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
import 'update_providers.dart' show updateOfferProvider;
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
    final hasUpdate = ref.watch(updateOfferProvider) != null;
    final session = ref.watch(authSessionProvider).value;
    final devices = ref.watch(devicesProvider).value ?? const <api.Device>[];
    // Reading TickerMode here makes this rebuild when the tab is shown or hidden.
    if (_frameDone && TickerMode.valuesOf(context).enabled) _wantStats = true;
    final all = _wantStats ? ref.watch(statsProvider(api.StatsPeriodKind.allTime)) : null;
    final profile = ref.watch(profileProvider).value;
    final name = profile?.displayName ?? 'Phone';
    void openAccount() => showAccountSheet(context, ref, session: session);
    void openEdit() => showEditProfile(context);
    final priv = ref.watch(privateSessionProvider).value ?? false;
    // The earliest of your first play (imports included) and any phone's first run.
    final firstPlay = ref.watch(firstPlayProvider).value;
    final starts = [...devices.map((d) => d.firstSeenAt.toInt()), ?firstPlay];
    final first = starts.isEmpty ? null : starts.reduce((a, b) => a < b ? a : b);
    final since = first == null ? null : DateTime.fromMillisecondsSinceEpoch(first);
    final line = since != null ? 'Since ${_months[since.month - 1]} ${since.year}' : 'On this $deviceWord';

    // The settings video: devices, listening time and shortcuts rise in y +40, 60 ms apart.
    Widget rise(int i, Widget w) => StaggerIn(index: i, delay: SereneMotion.stagger, offset: const Offset(0, 40), child: w);

    return ListView(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, SereneFit.realDp(context, SereneSizes.gapSectionTop), SereneSpace.gutter, SereneFit.realDp(context, SereneSizes.gapSectionTop)),
      children: [
        Row(children: [
          // Only the picture and the name open the editor: the account pill has its own tap.
          parts.PressDip(
            key: const Key('editPicture'),
            scale: 0.98,
            onTap: openEdit,
            child: ProfileAvatar(initial: profileInitial(profile?.displayName), path: profile?.avatarPath),
          ),
          SizedBox(width: SereneFit.realDp(context, SereneSizes.rowGap)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              parts.PressDip(
                key: const Key('profileCard'),
                scale: 0.98,
                onTap: openEdit,
                child: SizedBox(
                  width: double.infinity,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(name, key: const Key('profileName'), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.title),
                    SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
                    // Short on purpose; if it ever runs long it wraps to a second line, never "...".
                    Text(line, key: const Key('profileSince'), maxLines: 2, overflow: TextOverflow.visible, style: SereneType.meta),
                  ]),
                ),
              ),
              // Signed in: the tag opens the account panel. Signed out: a small Sign in pill opens the sign-in sheet.
              SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
              if (session != null)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: openAccount,
                  child: Semantics(
                    button: true,
                    label: 'Signed in, open account',
                    excludeSemantics: true,
                    child: SizedBox(
                      height: SereneFit.minTapOf(context),
                      child: const Align(alignment: Alignment.centerLeft, child: SereneTag('Signed in', key: Key('signedInPill'), icon: SereneIcons.check, tone: TagTone.outline)),
                    ),
                  ),
                )
              else
                SecondaryButton(key: const Key('signInPill'), label: 'Sign in', small: true, onPressed: openAccount),
              // The server ended the sign-in (a weak signal never lands here).
              if (session == null && ref.watch(authSessionProvider).hasError) ...[
                SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)),
                Text('Your account signed this $deviceWord out. Sign in again to sync.', key: const Key('signInEnded'), style: SereneType.meta),
              ],
              if (priv) ...[SizedBox(height: SereneFit.realDp(context, SereneSizes.gapInside)), const SereneTag('Private session', key: Key('privatePill'), icon: SereneIcons.eyeOff, tone: TagTone.outline)],
            ]),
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
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        const UpdateCard(),
        // The sync state lives in Settings > Your data, not here. No gap after an empty update card.
        if (hasUpdate) SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        rise(0, _AllTime(all: all, devices: devices, onTap: () => pushYou<void>(context, const StatsPage(), inTab: true))),
        SizedBox(height: SereneFit.realDp(context, SereneSizes.gapGroup)),
        rise(
          1,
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
              title: 'Your year in music',
              subtitle: 'Your last 12 months',
              onTap: () => pushYou<void>(context, const RecapPage(), inTab: true),
            ),
          ]),
        ),
      ],
    );
  }
}

/// The phase to show. "Syncing" means a round is running right now ([api.SyncStatus.roundRunning]);
/// the core keeps its phase on "syncing" while changes wait, but nothing is running then.
api.SyncPhase? syncShownPhase(api.SyncStatus? s) {
  if (s == null) return null;
  if (s.roundRunning && (s.phase == api.SyncPhase.upToDate || s.phase == api.SyncPhase.syncing)) return api.SyncPhase.syncing;
  if (s.phase == api.SyncPhase.syncing && s.lastSyncedAt != null) return api.SyncPhase.upToDate;
  return s.phase;
}

String syncPhaseText(api.SyncStatus? s) {
  if (s == null) return 'Checking';
  return switch (syncShownPhase(s)!) {
    api.SyncPhase.notConfigured => 'Not set up',
    api.SyncPhase.signedOut => 'Signed out',
    api.SyncPhase.syncing => 'Syncing',
    api.SyncPhase.upToDate => 'Synced now',
    api.SyncPhase.offline => 'Offline',
    api.SyncPhase.error => 'Sync problem',
  };
}

SourceHealth syncHealth(api.SyncStatus? s) => switch (syncShownPhase(s)) {
  api.SyncPhase.upToDate || api.SyncPhase.syncing => SourceHealth.ok,
  api.SyncPhase.offline || api.SyncPhase.signedOut || api.SyncPhase.notConfigured || null => SourceHealth.slow,
  api.SyncPhase.error => SourceHealth.down,
};

class _AllTime extends StatelessWidget {
  const _AllTime({required this.all, required this.devices, required this.onTap});
  final List<api.Device> devices;
  final VoidCallback onTap;
  /// Null while the numbers are not asked for yet (shows the same-size placeholder).
  final AsyncValue<api.StatsSummary>? all;
  @override
  Widget build(BuildContext context) {
    final s = all?.value;
    // One total; a line underneath only when more than one kind of device listened (phones are one).
    final split = s == null ? null : typeBreakdownText(s.totals.perDevice, devices);
    // The whole card, the streak disc included, opens Stats like the Stats row below.
    return Semantics(
      button: true,
      label: 'Open stats',
      child: parts.PressDip(
        key: const Key('allTimeTap'),
        scale: 0.98,
        onTap: onTap,
        shape: const RoundedRectangleBorder(borderRadius: SereneRadii.capsule),
        child: ListeningCapsule(
          key: const Key('allTime'),
          label: 'All time',
          value: s?.totals.total.text ?? '...',
          caption: split,
          streakDays: s?.streaks.currentDays,
        ),
      ),
    );
  }
}

/// "3 changes waiting": the calm words when some changes could not be sent.
String syncWaitingText(int n) => n == 1 ? '1 change waiting' : '$n changes waiting';

/// True when changes are stuck: the header and pill stop saying "synced".
bool syncWaiting(api.SyncStatus? s) =>
    (s?.failedChanges ?? 0) > 0 && s?.phase != api.SyncPhase.signedOut && s?.phase != api.SyncPhase.notConfigured;
