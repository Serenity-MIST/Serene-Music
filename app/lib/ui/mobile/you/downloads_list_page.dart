import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'data_parts.dart' show DataTag;
import 'playback_page.dart' show MkCollapse, MkPage;
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';
import 'song_cover.dart';

enum _Sort { recent, largest, smart }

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
    switch (_sort) {
      case _Sort.recent:
        s.sort((a, b) => (b.completedAt ?? b.requestedAt).compareTo(a.completedAt ?? a.requestedAt));
      case _Sort.largest:
        s.sort((a, b) => (b.bytesTotal ?? 0).compareTo(a.bytesTotal ?? 0));
      case _Sort.smart:
        s.sort((a, b) => (b.origin == api.DownloadOrigin.smart ? 1 : 0).compareTo(a.origin == api.DownloadOrigin.smart ? 1 : 0));
    }
    // Songs still coming down stay on top.
    s.sort((a, b) => (b.status == api.DownloadStatus.done ? 0 : 1).compareTo(a.status == api.DownloadStatus.done ? 0 : 1));
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final usage = ref.watch(storageUsageProvider).value;
    final free = ref.watch(freeBytesProvider).value;
    final limitMb = ref.watch(downloadRulesProvider).value?.storageLimitMb;
    final items = ref.watch(downloadedSongsProvider);
    final all = items.value ?? const <api.DownloadItem>[];
    final count = all.length;
    const labels = ['Recent', 'Largest', 'Smart first'];
    double r(double v) => SereneFit.realDp(context, v);

    return MkPage(
      title: 'Downloads',
      children: [
        SizedBox(height: r(SereneSizes.gapGroup)),
        _Summary(usage: usage, free: free, limitMb: limitMb),
        SizedBox(height: r(SereneSizes.gapGroup + SereneSizes.gapInside)),
        SecondaryButton(label: 'Remove smart downloads', icon: SereneIcons.trash, outlined: true, expand: true, onPressed: () => _removeAllSmart(all)),
        SizedBox(height: r(SereneSizes.gapSectionTop)),
        // The title and the select button share a row; the three sort choices are chips under it.
        Row(children: [
          Expanded(child: Text('Downloaded songs · $count', style: SereneType.section)),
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
        SizedBox(height: r(SereneSizes.gapInside)),
        ChipRow(
          key: const Key('sortChips'),
          labels: labels,
          selected: _sort.index,
          padding: EdgeInsets.zero,
          onSelected: (i) => setState(() => _sort = _Sort.values[i]),
        ),
        SizedBox(height: r(SereneSizes.gapGroup)),
        if (_select && _picked.isNotEmpty) ...[
          SerenePillButton(kind: ButtonKind.amber, label: 'Remove ${_picked.length} song${_picked.length == 1 ? '' : 's'}', expand: true, onPressed: () => _remove(_picked.toList())),
          SizedBox(height: r(SereneSizes.gapGroup)),
        ],
        asyncBody<List<api.DownloadItem>>(items, (list) {
          if (list.isEmpty) return const SereneEmptyState(message: 'No downloads yet. Find something to keep.');
          return Column(children: [
            for (final d in _sorted(list))
              MkCollapse(
                gone: _gone.contains(d.trackId),
                child: _Row(
                  d,
                  select: _select,
                  picked: _picked.contains(d.trackId),
                  onPick: () => setState(() => _picked.contains(d.trackId) ? _picked.remove(d.trackId) : _picked.add(d.trackId)),
                  onRemove: () => _remove([d.trackId]),
                ),
              ),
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
          line(SereneColors.ink14, 'Free on phone', free == null ? 'Not known yet' : formatBytes(free!)),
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
  const _Row(this.item, {required this.select, required this.picked, required this.onPick, required this.onRemove});
  final api.DownloadItem item;
  final bool select, picked;
  final VoidCallback onPick, onRemove;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(trackLabelProvider(item.trackId)).value;
    final smart = item.origin == api.DownloadOrigin.smart;
    final artist = (info?.$2 ?? '');
    final done = item.status == api.DownloadStatus.done;
    final total = item.bytesTotal?.toInt() ?? 0;
    final progress = total > 0 ? (item.bytesDone.toInt() / total).clamp(0.0, 1.0) : 0.0;

    Widget sub;
    if (done) {
      sub = SubtitleLine([if (artist.isNotEmpty) artist, if (total > 0) formatBytes(total)].join(' · '));
    } else {
      final (text, color) = switch (item.status) {
        api.DownloadStatus.downloading => ('Downloading · ${(progress * 100).round()}%', SereneColors.amber),
        api.DownloadStatus.queued => ('Queued', SereneColors.ink2),
        api.DownloadStatus.waitingWifi => ('Waiting for Wi-Fi', SereneColors.ink2),
        api.DownloadStatus.paused => ('Paused', SereneColors.ink2),
        _ => ('Failed', SereneColors.bad),
      };
      sub = Text.rich(
        TextSpan(children: [TextSpan(text: text, style: TextStyle(color: color)), if (artist.isNotEmpty) TextSpan(text: ' · $artist')]),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: SereneType.meta,
      );
    }

    double r(double v) => SereneFit.realDp(context, v);
    final cover = r(SereneSizes.rowCover);
    final mark = switch (item.status) {
      api.DownloadStatus.done => SereneDownloadStatus.done,
      api.DownloadStatus.downloading => SereneDownloadStatus.downloading,
      api.DownloadStatus.queued || api.DownloadStatus.waitingWifi || api.DownloadStatus.paused => SereneDownloadStatus.queued,
      _ => SereneDownloadStatus.none,
    };
    final art = SongCoverArt(id: item.trackId, size: cover);
    final lead = art;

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
            if (smart && done)
              Padding(
                padding: EdgeInsets.only(top: r(SereneSizes.gapInside)),
                child: const Align(alignment: Alignment.centerLeft, child: DataTag('Smart download')),
              ),
          ]),
        ),
        SizedBox(width: r(SereneSizes.gapInside)),
        SereneDownloadMark(status: mark, progress: progress),
        SizedBox(width: r(SereneSizes.gapInside)),
        // A visible 48 dp button, not a small mark with a bigger touch area.
        select
            ? IconCircleButton(
                key: Key('pick:${item.trackId}'),
                icon: SereneIcons.check,
                amber: picked,
                surface: !picked,
                iconColor: picked ? SereneColors.ground : SereneColors.ink3,
                tooltip: picked ? 'Selected' : 'Select',
                onPressed: onPick,
              )
            : IconCircleButton(
                key: Key('remove:${item.trackId}'),
                icon: SereneIcons.minus,
                surface: true,
                tooltip: 'Remove download',
                onPressed: onRemove,
              ),
      ]),
    );
    return select ? SerenePressable(onTap: onPick, scale: false, button: false, shape: const RoundedRectangleBorder(), child: row) : row;
  }
}

