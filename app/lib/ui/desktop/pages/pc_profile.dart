/// Profile: who you are, your account, and what you have listened to.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/state/private_session_provider.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import '../../mobile/browse/helpers.dart' show coverForNamed, imageForSize;
import '../../mobile/browse/nav.dart' show openArtist;
import '../../mobile/you/account_sheet.dart' show showAccountSheet;
import '../../mobile/you/activity_page.dart';
import '../../mobile/you/device_types.dart';
import '../../mobile/you/edit_profile.dart';
import '../../mobile/you/history_page.dart';
import '../../mobile/you/library_arriving.dart' show libraryArrivingProvider;
import '../../mobile/you/recap_page.dart';
import '../../mobile/you/stats_page.dart';
import '../../mobile/you/sync_capsule.dart' show syncCapsuleWords;
import '../../mobile/you/update_card.dart';
import '../../mobile/you/update_install.dart' show updateCardProvider;
import '../../mobile/you/you_backend.dart' show youBackendProvider;
import '../../mobile/you/you_common.dart';
import '../../mobile/you/you_providers.dart';
import '../pc_tiles.dart';
import 'pc_page.dart';
import 'pc_stats.dart' show PcAcross;

const _months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];

class PcProfile extends ConsumerWidget {
  const PcProfile({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authSessionProvider);
    final session = auth.value;
    final profile = ref.watch(profileProvider).value;
    final devices = ref.watch(devicesProvider).value ?? const <api.Device>[];
    final all = ref.watch(statsProvider(api.StatsPeriodKind.allTime)).value;
    final month = ref.watch(statsProvider(api.StatsPeriodKind.thisMonth)).value;
    final firstPlay = ref.watch(firstPlayProvider).value;
    final starts = [...devices.map((d) => d.firstSeenAt.toInt()), ?firstPlay]..sort();
    final since = starts.isEmpty ? null : DateTime.fromMillisecondsSinceEpoch(starts.first);
    final account = session == null
        ? auth.hasError
              ? 'Your account signed this PC out. Sign in again to sync.'
              : 'Not signed in. Your library is only on this PC.'
        : session.email ?? 'Signed in';
    final split = all == null ? null : typeBreakdownText(all.totals.perDevice, devices);
    final streak = all?.streaks.currentDays ?? 0;
    void open(Widget page) => pushYou<void>(context, page);

    return PcPage(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ProfileAvatar(initial: profileInitial(profile?.displayName), path: profile?.avatarPath, size: px(116)),
                    SizedBox(width: px(24)),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Semantics(header: true, child: Text(profile?.displayName ?? 'Your profile', maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.hero)),
                          SizedBox(height: px(6)),
                          Text(account, style: PcType.meta),
                          if (session != null) const _SyncLine(),
                          if (since != null) Text('Listening since ${_months[since.month - 1]} ${since.year}', style: PcType.meta),
                          if (ref.watch(privateSessionProvider).value ?? false) Text('Private session is on', style: PcType.meta.copyWith(color: SereneColors.amber)),
                        ],
                      ),
                    ),
                  ],
                ),
                SizedBox(height: px(20)),
                Wrap(
                  spacing: px(8),
                  runSpacing: px(8),
                  children: [
                    if (session == null) ...[
                      PcButton('Sign in', strong: true, onTap: () => showAccountSheet(context, ref, session: null)),
                      PcButton('Create an account', onTap: () => showAccountSheet(context, ref, session: null, create: true)),
                    ] else
                      ...[
                        const _SyncNow(),
                        PcButton('Account', icon: SereneIcons.profile, onTap: () => showAccountSheet(context, ref, session: session)),
                      ],
                    PcButton('Edit profile', icon: SereneIcons.edit, quiet: session == null, onTap: () => showEditProfile(context)),
                  ],
                ),
                if (ref.watch(updateCardProvider) != null) Padding(padding: EdgeInsets.only(top: px(20)), child: ConstrainedBox(constraints: BoxConstraints(maxWidth: px(520)), child: const UpdateCard())),
              ],
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: PcSize.gutter),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const PcSection('Your listening', inset: false),
                LayoutBuilder(
                  builder: (context, box) => PcAcross(
                    across: box.maxWidth >= px(900) ? 4 : 2,
                    gap: 16,
                    children: [
                      _Card(name: 'All time', value: all?.totals.total.text ?? '', under: [?split, if (streak > 1) '$streak days in a row'].join(', '), onTap: () => open(const StatsPage(initial: 4))),
                      _Card(name: 'This month', value: month?.totals.total.text ?? '', under: 'What you play most', onTap: () => open(const ActivityPage())),
                      _Card(name: 'Your year in music', value: 'Wrapped', under: 'The last 12 months', onTap: () => open(const RecapPage())),
                      _Card(name: 'History', value: all == null ? '' : sereneCount(all.totals.plays, 'play'), under: 'Every song, newest first', onTap: () => open(const HistoryPage())),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        if (all != null && all.topArtists.isNotEmpty) ...[
          const SliverToBoxAdapter(child: PcSection('Artists you play most')),
          PcGrid(
            [
              for (final a in all.topArtists)
                PcTileData(
                  title: a.artist.name,
                  subtitle: a.time.text,
                  cover: (s) => CoverArt(image: imageForSize(context, a.artist.artworkUrl, s * 2.7), gradient: coverForNamed(a.artist.artworkUrl, a.artist.name, a.artist.id), size: s),
                  onOpen: () => openArtist(context, a.artist.id, name: a.artist.name),
                ),
            ],
            rows: 1,
          ),
        ],
      ],
    );
  }
}

/// One way into your listening: a name, its number, and what is behind it.
class _Card extends StatelessWidget {
  const _Card({required this.name, required this.value, required this.under, required this.onTap});
  final String name, value, under;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => PcTap(
    onTap: onTap,
    color: PcColors.panel,
    radius: PcRadius.group,
    label: '$name, $value',
    child: Padding(
      padding: EdgeInsets.all(px(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: PcType.meta),
          SizedBox(height: px(6)),
          Text(value, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.page),
          SizedBox(height: px(6)),
          Text(under, maxLines: 1, overflow: TextOverflow.ellipsis, style: PcType.meta),
        ],
      ),
    ),
  );
}

/// How sync is doing, so it never just looks like nothing happens.
class _SyncLine extends ConsumerWidget {
  const _SyncLine();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final arriving = ref.watch(libraryArrivingProvider).value;
    final status = ref.watch(syncStatusProvider);
    final error = status.value?.lastError;
    final (lead, tail, _) = syncCapsuleWords(status.value);
    final words = arriving ?? (error != null ? 'Sync: ${plainError(error)}' : status.hasValue ? '$lead$tail' : null);
    return words == null ? const SizedBox.shrink() : Text(words, key: const Key('syncLine'), style: PcType.meta);
  }
}

class _SyncNow extends ConsumerStatefulWidget {
  const _SyncNow();
  @override
  ConsumerState<_SyncNow> createState() => _SyncNowState();
}

class _SyncNowState extends ConsumerState<_SyncNow> {
  bool _busy = false;

  Future<void> _run() async {
    setState(() => _busy = true);
    await guarded(context, () async {
      final r = await ref.read(youBackendProvider).syncNow();
      if (mounted) showSereneMessage(context, r.uploaded == 0 && r.downloaded == 0 ? 'Up to date' : 'Sent ${r.uploaded}, received ${r.downloaded}');
    });
    ref.invalidate(syncStatusProvider);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => PcButton(_busy ? 'Syncing…' : 'Sync now', icon: SereneIcons.sync, onTap: _busy ? null : _run);
}
