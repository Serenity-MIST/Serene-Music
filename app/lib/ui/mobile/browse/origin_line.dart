/// "From Spotify · updated 3 days ago" under an imported playlist's title (plan #6).
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../design/design.dart';
import 'feature_providers.dart';

/// The source's name for a link or plugin id: Spotify, YouTube, else the plugin id.
String sourceName(String url, String pluginId) {
  final u = url.toLowerCase();
  if (u.contains('spotify')) return 'Spotify';
  if (u.contains('youtu')) return 'YouTube';
  if (pluginId.isEmpty) return 'another app';
  return pluginId[0].toUpperCase() + pluginId.substring(1);
}

/// "just now", "5 minutes ago", "3 hours ago", "yesterday", "4 days ago", "2 weeks ago", "3 months ago".
String relativeTime(DateTime now, int ms) {
  final d = now.difference(DateTime.fromMillisecondsSinceEpoch(ms));
  String n(int v, String unit) => '$v $unit${v == 1 ? '' : 's'} ago';
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return n(d.inMinutes, 'minute');
  if (d.inDays < 1) return n(d.inHours, 'hour');
  if (d.inDays == 1) return 'yesterday';
  if (d.inDays < 14) return n(d.inDays, 'day');
  if (d.inDays < 60) return n(d.inDays ~/ 7, 'week');
  if (d.inDays < 365) return n(d.inDays ~/ 30, 'month');
  return n(d.inDays ~/ 365, 'year');
}

class PlaylistOriginLine extends ConsumerWidget {
  const PlaylistOriginLine({super.key, required this.playlistId, this.clock = DateTime.now});
  final String playlistId;
  final DateTime Function() clock;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final o = ref.watch(playlistOriginProvider(playlistId)).value;
    if (o == null) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(6), SereneSpace.gutter, 0),
      child: Text(
        'From ${sourceName(o.url, o.pluginId)} · updated ${relativeTime(clock(), o.lastUpdatedMs.toInt())}',
        key: const ValueKey('origin-line'),
        textAlign: TextAlign.center,
        style: SereneType.meta,
      ),
    );
  }
}
