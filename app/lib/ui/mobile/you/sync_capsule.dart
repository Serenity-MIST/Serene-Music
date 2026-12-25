import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/desktop/desktop.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'data_parts.dart';
import 'profile_page.dart' show syncHealth, syncPhaseText, syncShownPhase, syncWaiting, syncWaitingText;
import 'you_common.dart' show timeAgo;

/// The words of the sync capsule: "Live · synced now" with the second part
/// coloured by health. Other states say what is wrong instead.
/// "synced now" under a minute after the last finished round, then "synced 2 min ago".
String syncedAgoWords(api.SyncStatus? s, {DateTime? now}) {
  final at = s?.lastSyncedAt;
  if (at == null) return 'synced now';
  final ago = timeAgo(at.toInt(), now: now);
  return ago == 'just now' ? 'synced now' : 'synced $ago';
}

(String, String, SourceHealth) syncCapsuleWords(api.SyncStatus? s, {DateTime? now}) {
  final h = syncHealth(s);
  if (syncWaiting(s)) return ('', syncWaitingText(s!.failedChanges), SourceHealth.slow);
  return switch (syncShownPhase(s)) {
    api.SyncPhase.upToDate => ('Live · ', syncedAgoWords(s, now: now), h),
    api.SyncPhase.syncing => ('Live · ', 'syncing', h),
    _ => ('', syncPhaseText(s), h),
  };
}

/// "21:13" in the phone's time.
String clockText(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

/// The live sync capsule: a green-to-surface gradient pill, a dot in two soft
/// rings, the state in bold and a grey line under it. Your data and Sync and
/// restore both use it; [large] is the Sync and restore size.
class SyncCapsule extends StatefulWidget {
  const SyncCapsule({super.key, required this.status, required this.line, this.large = false, this.chevron = false, this.onTap});
  final api.SyncStatus? status;
  final String line;
  final bool large;
  final bool chevron;
  final VoidCallback? onTap;

  @override
  State<SyncCapsule> createState() => _SyncCapsuleState();
}

class _SyncCapsuleState extends State<SyncCapsule> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Keeps "synced 2 min ago" moving between sync events.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = widget.status;
    final line = widget.line;
    final chevron = widget.chevron;
    final onTap = widget.onTap;
    final (lead, tail, h) = syncCapsuleWords(status);
    final waiting = syncWaiting(status);
    final color = waiting ? SereneColors.ink2 : HealthDot.colorOf(h);
    if (isDesktop) {
      return KeyedSubtree(
        key: const Key('syncStatusCard'),
        child: PcGroup(children: [
          DataItem(
            leading: SizedBox(width: px(18), child: Center(child: SizedBox.square(dimension: px(8), child: DecoratedBox(decoration: BoxDecoration(shape: BoxShape.circle, color: color))))),
            title: '$lead$tail',
            subtitle: line,
            chevron: chevron,
            onTap: onTap,
          ),
        ]),
      );
    }
    double r(double v) => SereneFit.realDp(context, v);
    // Real dp from the size tokens: a 64 dp pill, the disc in the nav-pill disc size.
    final height = r(SereneSizes.navPillH);
    final outer = r(SereneSizes.navPillDisc);
    final mid = outer * 0.64;
    final dot = outer * 0.34;
    final capsule = LayoutBuilder(builder: (context, c) {
      // CSS linear-gradient(110deg, ...): direction and line length for this box.
      final a = 110 * math.pi / 180;
      final dx = math.sin(a), dy = -math.cos(a);
      final len = c.maxWidth * dx.abs() + height * dy.abs();
      final ax = dx * len / c.maxWidth, ay = dy * len / height;
      return Container(
        key: const Key('syncStatusCard'),
        constraints: BoxConstraints(minHeight: height),
        padding: EdgeInsets.only(left: r(SereneSizes.pillSidePad), right: r(SereneSizes.pillSidePad), top: r(SereneSizes.gapInside) / 2, bottom: r(SereneSizes.gapInside) / 2),
        decoration: BoxDecoration(
          borderRadius: SereneRadii.pill,
          gradient: LinearGradient(begin: Alignment(-ax, -ay), end: Alignment(ax, ay), colors: [waiting ? SereneColors.surface : SereneColors.syncGlow, SereneColors.surface, SereneColors.surface], stops: const [0, 0.68, 1]),
        ),
        child: Row(children: [
          Container(
            width: outer,
            height: outer,
            decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.12)),
            alignment: Alignment.center,
            child: Container(
              width: mid,
              height: mid,
              decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.22)),
              alignment: Alignment.center,
              child: Container(width: dot, height: dot, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
            ),
          ),
          SizedBox(width: r(SereneSizes.rowGap)),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                TextSpan(children: [TextSpan(text: lead), TextSpan(text: tail, style: TextStyle(color: h == SourceHealth.ok ? color : SereneColors.ink))]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: SereneType.rowStrong,
              ),
              Padding(padding: EdgeInsets.only(top: r(2)), child: Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
            ]),
          ),
          if (chevron) ...[SizedBox(width: r(SereneSizes.rowGap)), const DataChevron()],
        ]),
      );
    });
    return PressDip(onTap: onTap, scale: 0.985, child: capsule);
  }
}

