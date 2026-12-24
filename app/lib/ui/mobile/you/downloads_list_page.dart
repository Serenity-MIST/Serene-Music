import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/device_word.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'playback_page.dart' show MkCollapse, MkPage;
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';
import 'song_cover.dart';

enum _Sort { recent, largest, oldest }

/// Settings > Downloads > Downloaded songs: storage, and the list where you
/// remove songs. Songs are managed here, not played.
class DownloadsListPage extends ConsumerStatefulWidget {
  const DownloadsListPage({super.key});
  @override
  ConsumerState<DownloadsListPage> createState() => _DownloadsListPageState();
}

class _DownloadsListPageState extends ConsumerState<DownloadsListPage> {
  _Sort _sort = _Sort.recent;
  bool _select = false;
  final _picked = <String>{};
  final _gone = <String>{};

  YouBackend get _b => ref.read(youBackendProvider);

  Future<void> _remove(Iterable<String> ids) async {
    final list = ids.toList();
    setState(() => _gone.addAll(list));
    // Let the rows fade and close up before they leave the list.
    await Future<void>.delayed(SereneMotion.long + SereneMotion.fast);
    if (!mounted) return;
    final ok = await guarded(context, () async {
      for (final id in list) {
        await _b.removeDownload(id);
      }
    });
    if (!mounted) return;
    ref.invalidate(downloadsListProvider);
    ref.invalidate(storageUsageProvider);
    setState(() {
      _gone.removeAll(list);
      _picked.removeAll(list);
      if (!ok) _gone.clear();
    });
  }

  /// Keep: the core turns the smart or cached song into a real download, so it moves to 'You downloaded'.
  Future<void> _keep(String id) async {
    var wait = false;
    final ok = await guarded(context, () async => wait = (await _b.keepDownload(id)).needsMobileConfirmation);
    if (!mounted || !ok) return;
    if (wait) showSereneMessage(context, 'Connect to Wi-Fi to keep this song');
    ref.invalidate(downloadsListProvider);
    ref.invalidate(storageUsageProvider);
  }

  /// Retry: the core queues the failed song again, so it leaves 'Failed' for 'Downloading now'.
  Future<void> _retry(String id) async {
    var wait = false;
    final ok = await guarded(context, () async => wait = (await _b.retryDownload(id)).needsMobileConfirmation);
    if (!mounted || !ok) return;
    if (wait) showSereneMessage(context, 'Connect to Wi-Fi to retry this song');
    ref.invalidate(downloadsListProvider);
    ref.invalidate(storageUsageProvider);
  }

  Future<void> _removeAllSmart(List<api.DownloadItem> items) async {
    final smart = [for (final d in items) if (d.origin == api.DownloadOrigin.smart) d.trackId];
    if (smart.isEmpty) {
      showSereneMessage(context, 'No smart downloads to remove');
      return;
    }
    final yes = await showSereneSheet<bool>(
      context,
      builder: (ctx) => SheetScaffold(
        title: 'Remove ${smart.length} smart downloads?',
        subtitle: 'Songs you downloaded yourself stay. The rules can bring smart ones back.',
        child: Row(children: [
          Expanded(child: SecondaryButton(label: 'Keep them', onPressed: () => Navigator.of(ctx).pop(false))),
          SizedBox(width: SereneFit.realDp(ctx, SereneSizes.gapGroup)),
          Expanded(child: PrimaryButton(label: 'Remove', onPressed: () => Navigator.of(ctx).pop(true))),
        ]),
      ),
    );
    if (yes == true) await _remove(smart);
  }

  List<api.DownloadItem> _sorted(List<api.DownloadItem> l) {
    final s = [...l];
    int when(api.DownloadItem d) => (d.completedAt ?? d.requestedAt).toInt();
    switch (_sort) {
      case _Sort.recent:
        s.sort((a, b) => when(b).compareTo(when(a)));
      case _Sort.largest:
        s.sort((a, b) => (b.bytesTotal ?? 0).compareTo(a.bytesTotal ?? 0));
      case _Sort.oldest:
        s.sort((a, b) => when(a).compareTo(when(b)));
    }
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final usage = ref.watch(storageUsageProvider).value;
    final free = ref.watch(freeBytesProvider).value;
    final limitMb = ref.watch(downloadRulesProvider).value?.storageLimitMb;
    final items = ref.watch(downloadsListProvider);
    final all = items.value ?? const <api.DownloadItem>[];
    const labels = ['Recent', 'Largest', 'Oldest'];
    double r(double v) => SereneFit.realDp(context, v);

    Widget group(DownloadGroup g, String title, List<api.DownloadItem> rows) {
      if (rows.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(height: r(SereneSizes.gapSectionTop)),
        Text('$title · ${rows.length}', key: Key('group:${g.name}'), style: SereneType.section),
        SizedBox(height: r(SereneSizes.gapSectionBottom)),
        for (final d in _sorted(rows))
          MkCollapse(
            gone: _gone.contains(d.trackId),
            child: _Row(
              d,
              group: g,
              select: _select,
              picked: _picked.contains(d.trackId),
              onPick: () => setState(() => _picked.contains(d.trackId) ? _picked.remove(d.trackId) : _picked.add(d.trackId)),
              onRemove: () => _remove([d.trackId]),
              onKeep: () => _keep(d.trackId),
              onRetry: () => _retry(d.trackId),
            ),
          ),
      ]);
    }

    return MkPage(
      title: 'Downloads',
      children: [
        SizedBox(height: r(SereneSizes.gapGroup)),
        _Summary(usage: usage, free: free, limitMb: limitMb),
        SizedBox(height: r(SereneSizes.gapGroup + SereneSizes.gapInside)),
        SecondaryButton(label: 'Remove smart downloads', icon: SereneIcons.trash, outlined: true, expand: true, onPressed: () => _removeAllSmart(all)),
        SizedBox(height: r(SereneSizes.gapSectionTop)),
        // The sort chips and the select button share a row.
        Row(children: [
          Expanded(
            child: ChipRow(
              key: const Key('sortChips'),
              labels: labels,
              selected: _sort.index,
              padding: EdgeInsets.zero,
              onSelected: (i) => setState(() => _sort = _Sort.values[i]),
            ),
          ),
          SizedBox(width: r(SereneSizes.gapInside)),
          IconCircleButton(
            key: const Key('selectSongs'),
            icon: SereneIcons.checkCircle,
            filled: _select,
            tooltip: _select ? 'Stop selecting' : 'Select songs',
            onPressed: () => setState(() {
              _select = !_select;
              _picked.clear();
            }),
          ),
        ]),
        SizedBox(height: r(SereneSizes.gapGroup)),
        if (_select && _picked.isNotEmpty) ...[
          SerenePillButton(kind: ButtonKind.amber, label: 'Remove ${_picked.length} song${_picked.length == 1 ? '' : 's'}', expand: true, onPressed: () => _remove(_picked.toList())),
          SizedBox(height: r(SereneSizes.gapGroup)),
        ],
        asyncBody<List<api.DownloadItem>>(items, (list) {
          List<api.DownloadItem> of(DownloadGroup g) => [for (final d in list) if (downloadGroupOf(d) == g) d];
          final mine = of(DownloadGroup.mine), smart = of(DownloadGroup.smart), failed = of(DownloadGroup.failed);
          if (mine.isEmpty && smart.isEmpty && failed.isEmpty) return const SereneEmptyState(message: 'No downloads yet. Find something to keep.');
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            group(DownloadGroup.mine, 'You downloaded', mine),
            group(DownloadGroup.smart, 'Smart and recently played', smart),
            group(DownloadGroup.failed, 'Failed', failed),
          ]);
        }, onRetry: () => ref.invalidate(downloadsListProvider)),
      ],
    );
  }
}

/// The storage ring and its three lines.
class _Summary extends StatelessWidget {
  const _Summary({required this.usage, required this.free, this.limitMb});
  final api.StorageUsage? usage;
  final int? free;
  final int? limitMb;
  @override
  Widget build(BuildContext context) {
    // Smart here includes the recently played cache, so the ring and the centre number are the
    // same total as Settings and the Downloads page (manual + smart + cache).
    final manual = usage?.manualBytes.toInt() ?? 0;
    final smart = (usage?.smartBytes.toInt() ?? 0) + (usage?.cacheBytes.toInt() ?? 0);
    final limit = usage?.limitBytes.toInt() ?? 0;
    final total = manual + smart + (free ?? math.max(0, limit - smart));
    Widget line(Color dot, String a, String b) => Row(children: [
      Container(width: dp(24), height: dp(24), decoration: BoxDecoration(shape: BoxShape.circle, color: dot)),
      SizedBox(width: dp(18)),
      Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(a, style: SereneType.rowStrong),
          Text(b, style: SereneType.meta),
        ]),
      ),
    ]);
    return Row(children: [
      SizedBox(
        width: dp(240),
        height: dp(240),
        child: Stack(alignment: Alignment.center, children: [
          CustomPaint(size: Size.square(dp(240)), painter: _StoragePainter(total == 0 ? 0 : manual / total, total == 0 ? 0 : smart / total)),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text(formatBytes(manual + smart), style: TextStyle(fontFamily: SereneType.family, fontSize: dp(48), fontWeight: FontWeight.w900, height: 1.2, color: SereneColors.ink)),
            Text('used', style: SereneType.meta),
          ]),
        ]),
      ),
      SizedBox(width: dp(48)),
      Expanded(
        child: Column(children: [
          line(SereneColors.amber, 'You downloaded', '${formatBytes(manual)} · never auto-removed'),
          SizedBox(height: dp(20)),
          line(SereneColors.ink.withValues(alpha: 0.55), 'Smart and recently played', '${formatBytes(smart)} of ${formatMb(limitMb ?? (limit / 1e6).round())} limit'),
          SizedBox(height: dp(20)),
          line(SereneColors.ink14, 'Free on $deviceWord', free == null ? 'Not known yet' : formatBytes(free!)),
        ]),
      ),
    ]);
  }
}

/// Ring of 24 px stroke on a 240 box: track, what you downloaded (amber), smart (pale),
/// each arc a little apart, starting at the top.
class _StoragePainter extends CustomPainter {
  _StoragePainter(this.manual, this.smart);
  final double manual, smart;
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 240;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: 102 * k);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 24 * k
      ..color = SereneColors.line;
    canvas.drawCircle(rect.center, rect.width / 2, p);
    const gap = 8 / 102; // 8 px of arc between the two
    final a = manual * 2 * math.pi, s = smart * 2 * math.pi;
    if (a > 0) canvas.drawArc(rect, -math.pi / 2, a, false, p..color = SereneColors.amber);
    if (s > 0) canvas.drawArc(rect, -math.pi / 2 + a + (a > 0 ? gap : 0), s, false, p..color = SereneColors.ink.withValues(alpha: 0.55));
  }

  @override
  bool shouldRepaint(_StoragePainter o) => o.manual != manual || o.smart != smart;
}

class _Row extends ConsumerWidget {
  const _Row(
    this.item, {
    required this.group,
    required this.select,
    required this.picked,
    required this.onPick,
    required this.onRemove,
    required this.onKeep,
    required this.onRetry,
  });
  final api.DownloadItem item;
  final DownloadGroup group;
  final bool select, picked;
  final VoidCallback onPick, onRemove, onKeep, onRetry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(trackLabelProvider(item.trackId)).value;
    final artist = (info?.$2 ?? '');
    final total = item.bytesTotal?.toInt() ?? 0;
    double r(double v) => SereneFit.realDp(context, v);

    // One calm line: "Artist · 1.5 MB", with a small label after it for smart songs ("Smart",
    // "Recently played"). Both parts stay on one line and end with ... when the row is too narrow; sizes never change.
    final meta = [if (artist.isNotEmpty) artist, if (total > 0) formatBytes(total)].join(' · ');
    final label = group == DownloadGroup.smart ? (isCacheItem(item) ? 'Recently played' : 'Smart') : null;
    final Widget sub;
    if (group == DownloadGroup.failed) {
      // No red: failed uses the muted state colour, the same as waiting and paused.
      sub = Text.rich(
        TextSpan(children: [TextSpan(text: 'Failed', style: TextStyle(color: SereneColors.ink2)), if (artist.isNotEmpty) TextSpan(text: ' · $artist')]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: SereneType.meta,
      );
    } else {
      sub = Row(children: [
        Flexible(child: Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
        if (label != null) Flexible(child: Text(meta.isEmpty ? label : ' · $label', key: Key('label:${item.trackId}'), maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
      ]);
    }

    final cover = r(SereneSizes.rowCover);
    final lead = SongCoverArt(id: item.trackId, size: cover);

    Widget action() {
      if (select) {
        return IconCircleButton(
          key: Key('pick:${item.trackId}'),
          icon: SereneIcons.check,
          amber: picked,
          surface: !picked,
          iconColor: picked ? SereneColors.ground : SereneColors.ink3,
          tooltip: picked ? 'Selected' : 'Select',
          onPressed: onPick,
        );
      }
      // Visible 48 dp buttons, not small marks with a bigger touch area.
      return Row(mainAxisSize: MainAxisSize.min, children: [
        if (group == DownloadGroup.smart) ...[
          IconCircleButton(key: Key('keep:${item.trackId}'), icon: SereneIcons.download, amber: true, tooltip: 'Keep', onPressed: onKeep),
          SizedBox(width: r(SereneSizes.gapInside)),
        ],
        if (group == DownloadGroup.failed) ...[
          IconCircleButton(key: Key('retry:${item.trackId}'), icon: SereneIcons.refresh, surface: true, tooltip: 'Retry', onPressed: onRetry),
          SizedBox(width: r(SereneSizes.gapInside)),
        ],
        IconCircleButton(key: Key('remove:${item.trackId}'), icon: SereneIcons.minus, surface: true, tooltip: 'Remove download', onPressed: onRemove),
      ]);
    }

    final row = Container(
      constraints: BoxConstraints(minHeight: r(SereneSizes.rowH)),
      padding: EdgeInsets.symmetric(vertical: r(SereneSizes.gapInside)),
      child: Row(children: [
        lead,
        SizedBox(width: r(SereneSizes.rowGap)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(info?.$1 ?? '...', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            Padding(padding: EdgeInsets.only(top: r(2)), child: sub),
          ]),
        ),
        SizedBox(width: r(SereneSizes.gapInside)),
        if (group == DownloadGroup.mine && !select) ...[
          const SereneDownloadMark(status: SereneDownloadStatus.done, progress: 0),
          SizedBox(width: r(SereneSizes.gapInside)),
        ],
        action(),
      ]),
    );
    return select ? SerenePressable(onTap: onPick, scale: false, button: false, shape: const RoundedRectangleBorder(), child: row) : row;
  }
}
