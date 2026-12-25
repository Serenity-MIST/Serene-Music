import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'downloads_list_page.dart';
import 'playback_page.dart' show MkGroup, MkItem, MkLabel, MkNav, MkPage, MkSubtitle, MkToggle;
import 'you_common.dart';
import 'downloading_now.dart';
import 'setting_anchor.dart';
import 'smart_downloads_data.dart';
import 'storage_size_dialog.dart';
import 'you_providers.dart';

/// The mobile data cap slider runs 0 to 5 GB (the knob position on the Downloads mockup).
/// The far end of the cap means no cap. The storage size has no slider: it is typed or picked on a wheel.
const _capScaleMb = 5000;

const cacheExplanation =
    'Songs you play are kept on this $deviceWord for 14 days, so playing them again starts at once and uses no data. '
    "A song you keep coming back to is saved for good: 3 plays a day on 3 days, 2 a day on 4 days, or 1 a day on 8 days "
    "(the days don't need to be in a row). A play counts after half the song or 30 seconds. "
    'When space runs out, the least played songs go first.';

/// Settings > Downloads: the rules. The last row opens the managed list.
class DownloadsPage extends ConsumerWidget {
  const DownloadsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rules = ref.watch(downloadRulesProvider);
    final usage = ref.watch(storageUsageProvider).value;
    final smart = ref.watch(smartDownloadsProvider).value;
    final n = ref.read(downloadRulesProvider.notifier);

    List<Widget> body(api.DownloadRules r) {
      final mobile = r.network == api.NetworkPolicy.any;
      final cap = r.monthlyMobileCapMb;
      final files = ref.watch(songsOnPhoneCountProvider).value ?? 0;
      return [
        const DownloadingNowSection(),
        const MkSubtitle('What this $deviceWord keeps, and when. Rules stay on this $deviceWord.', top: 14),
        if (!isPc) const MkLabel('Download over', top: 24, bottom: 10),
        // On Wi-Fi only there is no cap to show: a search for it points here.
        if (!isPc) SettingAnchor(id: mobile ? 'downloads.over' : 'downloads.cap', child: SettingAnchor(id: 'downloads.network', child: SereneSegmented<int>(
          segments: indexSegments(const ['Wi-Fi only', 'Wi-Fi and mobile data']),
          selected: mobile ? 1 : 0,
          onChanged: (i) => n.edit((c) => copyRules(c, network: i == 0 ? api.NetworkPolicy.wifiOnly : api.NetworkPolicy.any)),
        ))),
        if (mobile && !isPc) ...[
          SizedBox(height: isDesktop ? px(20) : dp(20)),
          SettingAnchor(id: 'downloads.cap', child: _LimitBlock(
            title: 'Monthly mobile data cap',
            value: cap == null ? 'No limit' : formatMb(cap),
            fraction: (cap ?? _capScaleMb) / _capScaleMb,
            fillTo: usage == null ? 0 : usage.mobileBytesThisMonth / 1e6 / _capScaleMb,
            used: usage == null ? '0 GB' : formatDataGb(usage.mobileBytesThisMonth),
            usedRest: ' downloaded this month',
            end: 'then waits for Wi-Fi',
            onChanged: (f) {
              final mb = (f * _capScaleMb / 100).round() * 100;
              n.edit((c) => copyRules(c, monthlyMobileCapMb: mb >= _capScaleMb ? null : mb.clamp(500, _capScaleMb)));
            },
          )),
        ],
        SizedBox(height: isDesktop ? px(20) : dp(20)),
        MkGroup(children: [
          SettingAnchor(id: 'downloads.smart', child: MkToggle(
            icon: SereneIcons.sparkles,
            title: 'Smart downloads',
            subtitle: 'Keeps what you play lately on this $deviceWord',
            value: r.enabled,
            onChanged: (v) => setSmartEnabled(ref, v),
          )),
        ]),
        const MkSubtitle(cacheExplanation, top: 12),
        const MkLabel('What counts', top: 22, bottom: 10),
        MkGroup(children: [
          SettingAnchor(id: 'downloads.liked', child: MkToggle(title: 'Liked songs', value: r.includeLiked, onChanged: (v) => n.edit((c) => copyRules(c, includeLiked: v)))),
          SettingAnchor(id: 'downloads.mixes', child: MkToggle(title: 'Daily mixes', value: r.includeDailyMixes, onChanged: (v) => n.edit((c) => copyRules(c, includeDailyMixes: v)))),
        ]),
        SizedBox(height: isDesktop ? px(20) : dp(20)),
        if (smart != null) SettingAnchor(id: 'downloads.storage', child: _StorageBlock(settings: smart)),
        SizedBox(height: isDesktop ? px(20) : dp(20)),
        MkGroup(children: [
          SettingAnchor(id: 'downloads.charging', child: MkToggle(icon: SereneIcons.bolt, title: 'Only while charging', subtitle: 'Smart downloads only', value: r.onlyWhileCharging, onChanged: (v) => n.edit((c) => copyRules(c, onlyWhileCharging: v)))),
          SettingAnchor(id: 'downloads.songs', child: MkNav(icon: SereneIcons.download, title: 'Songs on this $deviceWord · $files', subtitle: 'Remove songs or keep smart ones', onTap: () => pushYou(context, const DownloadsListPage()))),
        ]),
      ];
    }

    return MkPage(
      title: 'Downloads',
      children: rules.when(
        skipLoadingOnReload: true, // a sync keeps what is shown until the new is ready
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
      SizedBox(height: dp(12)),
      SereneSlider(value: fraction, used: fillTo, showValue: false, semanticLabel: title, semanticValue: value, onChanged: onChanged),
      SizedBox(height: dp(10)),
      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Flexible(
          child: Text.rich(TextSpan(children: [
            TextSpan(text: used, style: const TextStyle(color: SereneColors.amber)),
            TextSpan(text: usedRest),
          ]), style: SereneType.meta),
        ),
        SizedBox(width: dp(16)),
        Flexible(child: Text(end, textAlign: TextAlign.end, style: SereneType.meta)),
      ]),
    ]),
  );
}


/// Storage row (opens the size dialog) and a plain, not draggable, usage bar.
class _StorageBlock extends ConsumerWidget {
  const _StorageBlock({required this.settings});
  final SmartDownloadsSettings settings;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final used = sizeText(settings.usedMb);
    final limit = sizeText(settings.limitMb);
    final rec = settings.recommendedMb;
    final cache = settings.cacheMb;
    final row = MkItem(
      title: 'Storage',
      subtitle: rec == null ? null : 'Recommended: ${sizeText(rec)}',
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(limit, style: SereneType.value),
        SizedBox(width: SereneFit.realDp(context, SereneSizes.gapInside)),
        SereneIcon(SereneIcons.chevronRight, size: SereneFit.realDp(context, SereneSizes.chevron), color: SereneColors.ink3),
      ]),
      onTap: () async {
        final mb = await showStorageSizeDialog(context, currentMb: settings.limitMb, recommendedMb: settings.recommendedMb);
        if (mb != null) await setSmartLimitMb(ref, mb);
      },
    );
    final usage = <Widget>[
      SizedBox(height: dp(16)),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: dp(4)),
        child: Semantics(
          label: 'Storage used',
          value: '$used of $limit',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(dp(12)),
            child: Stack(children: [
              Container(height: dp(14), color: SereneColors.track),
              FractionallySizedBox(widthFactor: settings.usedFraction, child: Container(height: dp(14), color: SereneColors.amber)),
            ]),
          ),
        ),
      ),
      SizedBox(height: dp(10)),
      Padding(
        padding: EdgeInsets.symmetric(horizontal: dp(4)),
        child: Text.rich(TextSpan(children: [
          TextSpan(text: used, style: const TextStyle(color: SereneColors.amber)),
          TextSpan(text: ' of $limit used'),
          if (cache > 0) TextSpan(text: ' · incl. ${sizeText(cache)} recently played'),
        ]), key: const Key('storageUsedLine'), style: SereneType.meta),
      ),
    ];
    if (isDesktop) {
      return PcGroup(children: [
        row,
        Padding(padding: EdgeInsets.fromLTRB(px(16), px(4), px(16), px(12)), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: usage)),
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      MkGroup(children: [row]),
      ...usage,
    ]);
  }
}
