import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'downloads_list_page.dart';
import 'playback_page.dart' show MkGroup, MkLabel, MkNav, MkPage, MkSeg, MkSlider, MkSubtitle, MkToggle;
import 'you_common.dart';
import 'you_providers.dart';

const recentChoices = [7, 14, 30];

/// The mobile data cap slider runs 0 to 5 GB, the storage limit 0 to 16 GB
/// (the knob positions on the Downloads mockup). The far end of the cap means no cap.
const _capScaleMb = 5000;
const _limitScaleMb = 16000;

/// Settings > Downloads: the rules. The last row opens the managed list.
class DownloadsPage extends ConsumerWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules = ref.watch(downloadRulesProvider);
    final usage = ref.watch(storageUsageProvider).value;
    final n = ref.read(downloadRulesProvider.notifier);

    List<Widget> body(api.DownloadRules r) {
      final mobile = r.network == api.NetworkPolicy.any;
      final cap = r.monthlyMobileCapMb;
      final files = usage?.files ?? 0;
      return [
        const MkSubtitle('What this phone keeps, and when. Rules stay on this phone.', top: 14),
        const MkLabel('Download over', top: 24, bottom: 10),
        MkSeg(
          options: const ['Wi-Fi only', 'Wi-Fi and mobile data'],
          height: 78,
          selected: mobile ? 1 : 0,
          onChanged: (i) => n.edit((c) => copyRules(c, network: i == 0 ? api.NetworkPolicy.wifiOnly : api.NetworkPolicy.any)),
        ),
        if (mobile) ...[
          SizedBox(height: dp(20)),
          _LimitBlock(
            title: 'Monthly mobile data cap',
            value: cap == null ? 'No limit' : formatMb(cap),
            fraction: (cap ?? _capScaleMb) / _capScaleMb,
            fillTo: usage == null ? 0 : usage.mobileBytesThisMonth / 1e6 / _capScaleMb,
            used: usage == null ? '0 GB' : _gb(usage.mobileBytesThisMonth),
            usedRest: ' used this month',
            end: 'then waits for Wi-Fi',
            onChanged: (f) {
              final mb = (f * _capScaleMb / 100).round() * 100;
              n.edit((c) => copyRules(c, monthlyMobileCapMb: mb >= _capScaleMb ? null : mb.clamp(500, _capScaleMb)));
            },
          ),
        ],
        SizedBox(height: dp(20)),
        MkGroup(children: [
          MkToggle(
            icon: SereneIcons.sparkles,
            title: 'Smart downloads',
            subtitle: 'Keeps what you play lately on this phone',
            value: r.enabled,
            onChanged: (v) => n.edit((c) => copyRules(c, enabled: v)),
          ),
        ]),
        const MkLabel('What counts', top: 22, bottom: 10),
        MkGroup(children: [
          MkToggle(
            title: 'Recent playlists and albums',
            value: r.includeRecentPlaylists || r.includeRecentAlbums,
            onChanged: (v) => n.edit((c) => copyRules(c, includeRecentPlaylists: v, includeRecentAlbums: v)),
          ),
          MkToggle(title: 'Liked songs', value: r.includeLiked, onChanged: (v) => n.edit((c) => copyRules(c, includeLiked: v))),
          MkToggle(title: 'Daily mixes', value: r.includeDailyMixes, onChanged: (v) => n.edit((c) => copyRules(c, includeDailyMixes: v))),
        ]),
        const MkLabel('Recent means the last', top: 22, bottom: 10),
        MkSeg(
          options: [for (final d in recentChoices) '$d days'],
          height: 78,
          selected: recentChoices.contains(r.recentDays) ? recentChoices.indexOf(r.recentDays) : 1,
          onChanged: (i) => n.edit((c) => copyRules(c, recentDays: recentChoices[i])),
        ),
        SizedBox(height: dp(20)),
        _LimitBlock(
          title: 'Storage limit',
          value: formatMb(r.storageLimitMb),
          fraction: r.storageLimitMb / _limitScaleMb,
          fillTo: usage == null ? 0 : usage.smartBytes / 1e6 / _limitScaleMb,
          used: usage == null ? '0 GB' : formatBytes(usage.smartBytes),
          usedRest: ' of ${formatMb(r.storageLimitMb)} used',
          end: 'oldest smart ones go first',
          onChanged: (f) => n.edit((c) => copyRules(c, storageLimitMb: ((f * _limitScaleMb / 500).round() * 500).clamp(1000, _limitScaleMb))),
        ),
        SizedBox(height: dp(20)),
        MkGroup(children: [
          MkToggle(icon: SereneIcons.bolt, title: 'Only while charging', value: r.onlyWhileCharging, onChanged: (v) => n.edit((c) => copyRules(c, onlyWhileCharging: v))),
          MkNav(icon: SereneIcons.download, title: 'Downloaded songs · $files', subtitle: 'Never removed by the rules above', onTap: () => pushYou(context, const DownloadsListPage())),
        ]),
      ];
    }

    return MkPage(
      title: 'Downloads',
      children: rules.when(
        data: body,
        loading: () => const [SkeletonRow(), SkeletonRow()],
        error: (e, _) => [ErrorState(title: 'Could not load this', message: plainError(e), onRetry: () => ref.invalidate(downloadRulesProvider))],
      ),
    );
  }
}

/// Block pill holding a limit slider (.sl-block): title and bold value, the slider
/// (grey up to the knob = the limit, amber = what is used), a line of text under it.
class _LimitBlock extends StatelessWidget {
  const _LimitBlock({required this.title, required this.value, required this.fraction, required this.fillTo, required this.used, required this.usedRest, required this.end, required this.onChanged});
  final String title, value, used, usedRest, end;
  final double fraction, fillTo;
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) => Container(
    padding: EdgeInsets.fromLTRB(dp(48), dp(22), dp(48), dp(24)),
    decoration: BoxDecoration(color: SereneColors.surface, borderRadius: BorderRadius.circular(dp(60))),
    child: Column(children: [
      Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
        Expanded(child: Text(title, style: SereneType.row)),
        Text(value, style: SereneType.value),
      ]),
      SizedBox(height: dp(32 - MkSlider.overhang)),
      MkSlider(fraction: fraction, fillTo: fillTo, capToKnob: true, onChanged: onChanged),
      SizedBox(height: dp(26 - MkSlider.overhang)),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text.rich(TextSpan(children: [
          TextSpan(text: used, style: const TextStyle(color: SereneColors.amber)),
          TextSpan(text: usedRest),
        ]), style: SereneType.meta),
        Text(end, style: SereneType.meta),
      ]),
    ]),
  );
}

/// "0.6 GB" (not "600 MB"): data use is counted in gigabytes from 0.1 up.
String _gb(num bytes) => bytes >= 1e8 ? '${(bytes / 1e9).toStringAsFixed(1)} GB' : formatBytes(bytes);
