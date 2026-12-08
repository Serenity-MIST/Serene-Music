import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'data_parts.dart';
import 'profile_page.dart' show syncHealth, syncPhaseText, syncWaiting, syncWaitingText;

/// The words of the sync capsule: "Live · synced now" with the second part
/// coloured by health. Other states say what is wrong instead.
(String, String, SourceHealth) syncCapsuleWords(api.SyncStatus? s) {
  final h = syncHealth(s);
  if (syncWaiting(s)) return ('', syncWaitingText(s!.failedChanges), SourceHealth.slow);
  return switch (s?.phase) {
    api.SyncPhase.upToDate => ('Live · ', 'synced now', h),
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
class SyncCapsule extends StatelessWidget {
  const SyncCapsule({super.key, required this.status, required this.line, this.large = false, this.chevron = false, this.onTap});
  final api.SyncStatus? status;
  final String line;
  final bool large;
  final bool chevron;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (lead, tail, h) = syncCapsuleWords(status);
    final waiting = syncWaiting(status);
    final color = waiting ? SereneColors.ink2 : HealthDot.colorOf(h);
    final height = large ? 220.0 : 200.0;
    final outer = large ? 140.0 : 136.0;
    final mid = large ? 84.0 : 80.0;
    final dot = large ? 40.0 : 38.0;
    final fontPx = large ? 44.0 : 42.0;
    final capsule = LayoutBuilder(builder: (context, c) {
      // CSS linear-gradient(110deg, ...): direction and line length for this box.
      final a = 110 * math.pi / 180;
      final dx = math.sin(a), dy = -math.cos(a);
      final len = c.maxWidth * dx.abs() + dp(height) * dy.abs();
      final ax = dx * len / c.maxWidth, ay = dy * len / dp(height);
      return Container(
        key: const Key('syncStatusCard'),
        height: dp(height),
        padding: EdgeInsets.only(left: dp(large ? 40 : 32), right: dp(large ? 56 : 44)),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(dp(height / 2)),
          gradient: LinearGradient(begin: Alignment(-ax, -ay), end: Alignment(ax, ay), colors: [waiting ? SereneColors.surface : SereneColors.syncGlow, SereneColors.surface, SereneColors.surface], stops: const [0, 0.68, 1]),
        ),
        child: Row(children: [
          Container(
            width: dp(outer),
            height: dp(outer),
            decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.12)),
            alignment: Alignment.center,
            child: Container(
              width: dp(mid),
              height: dp(mid),
              decoration: BoxDecoration(shape: BoxShape.circle, color: color.withValues(alpha: 0.22)),
              alignment: Alignment.center,
              child: Container(width: dp(dot), height: dp(dot), decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
            ),
          ),
          SizedBox(width: dp(large ? 36 : 32)),
          Expanded(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.rich(
                TextSpan(children: [TextSpan(text: lead), TextSpan(text: tail, style: TextStyle(color: h == SourceHealth.ok ? color : SereneColors.ink))]),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontFamily: 'Inter', fontWeight: FontWeight.w700, fontSize: dp(fontPx), height: 1.2, color: SereneColors.ink),
              ),
              Padding(padding: EdgeInsets.only(top: dp(8)), child: Text(line, maxLines: 2, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
            ]),
          ),
          if (chevron) ...[SizedBox(width: dp(32)), const DataChevron()],
        ]),
      );
    });
    return PressDip(onTap: onTap, scale: 0.985, child: capsule);
  }
}

