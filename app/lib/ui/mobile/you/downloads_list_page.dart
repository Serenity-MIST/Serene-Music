import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'playback_page.dart' show MkCollapse, MkPage, MkPress;
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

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
    await Future<void>.delayed(const Duration(milliseconds: 550));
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
      toast(context, 'No smart downloads to remove');
      return;
    }
    final yes = await showSereneSheet<bool>(
      context,
      builder: (ctx) => SheetScaffold(
        title: 'Remove ${smart.length} smart downloads?',
        subtitle: 'Songs you downloaded yourself stay. The rules can bring smart ones back.',
        child: Row(children: [
          Expanded(child: SecondaryButton(label: 'Keep them', onPressed: () => Navigator.of(ctx).pop(false))),
          SizedBox(width: dp(24)),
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
    final items = ref.watch(downloadsListProvider);
    final all = items.value ?? const <api.DownloadItem>[];
    final count = usage?.files ?? all.length;
    const label = {_Sort.recent: 'Recent', _Sort.largest: 'Largest', _Sort.smart: 'Smart first'};

    return MkPage(
      title: 'Downloads',
      children: [
        SizedBox(height: dp(40)),
        _Summary(usage: usage, free: free),
        SizedBox(height: dp(36)),
        MkPress(
          onTap: () => _removeAllSmart(all),
          child: Container(
            height: dp(110),
            alignment: Alignment.center,
            decoration: BoxDecoration(borderRadius: SereneRadii.pill, border: Border.all(color: SereneColors.outline, width: dp(3))),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              SereneIcon(SereneIcons.trash, size: dp(44), color: SereneColors.ink),
              SizedBox(width: dp(16)),
              Text('Remove all smart downloads', style: SereneType.button),
            ]),
          ),
        ),
        SizedBox(height: dp(48)),
        Row(children: [
          Expanded(child: Text('Downloaded songs · $count', style: SereneType.section)),
          MkPress(
            onTap: () => setState(() => _sort = _Sort.values[(_sort.index + 1) % _Sort.values.length]),
            child: Container(
              height: dp(96),
              padding: EdgeInsets.symmetric(horizontal: dp(36)),
              decoration: const BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                SereneIcon(SereneIcons.sort, size: dp(36), color: SereneColors.chipText),
                SizedBox(width: dp(14)),
                Text(label[_sort]!, style: SereneType.chip),
              ]),
            ),
          ),
          SizedBox(width: dp(18)),
          MkPress(
            onTap: () => setState(() {
              _select = !_select;
              _picked.clear();
            }),
            child: Container(
              width: dp(96),
              height: dp(96),
              decoration: BoxDecoration(shape: BoxShape.circle, color: _select ? SereneColors.ink : SereneColors.fill),
              child: Center(child: SereneIcon(SereneIcons.checkCircle, size: dp(44), color: _select ? SereneColors.ground : SereneColors.ink)),
            ),
          ),
        ]),
        if (_select && _picked.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: dp(14)),
            child: SerenePillButton(label: 'Remove ${_picked.length} song${_picked.length == 1 ? '' : 's'}', kind: ButtonKind.amber, expand: true, onPressed: () => _remove(_picked.toList())),
          ),
        SizedBox(height: dp(14)),
        asyncBody<List<api.DownloadItem>>(items, (list) {
          if (list.isEmpty) return const NoteLine('Nothing is downloaded yet.');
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
  const _Summary({required this.usage, required this.free});
  final api.StorageUsage? usage;
  final int? free;
  @override
  Widget build(BuildContext context) {
    final manual = usage?.manualBytes.toInt() ?? 0, smart = usage?.smartBytes.toInt() ?? 0;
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
          line(SereneColors.ink.withValues(alpha: 0.55), 'Smart downloads', '${formatBytes(smart)} of ${formatMb((limit / 1e6).round())} limit'),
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
    final cover = ref.watch(songCoverProvider)(item.trackId);
    final smart = item.origin == api.DownloadOrigin.smart;
    final artist = (info?.$2 ?? '');
    final done = item.status == api.DownloadStatus.done;
    final total = item.bytesTotal?.toInt() ?? 0;
    final progress = total > 0 ? (item.bytesDone.toInt() / total).clamp(0.0, 1.0) : 0.0;

    Widget sub;
    if (done) {
      sub = SubtitleLine([if (artist.isNotEmpty) artist, if (total > 0) formatBytes(total)].join(' · '), downloaded: true);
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

    final art = CoverArt(cover: cover, size: dp(96));
    final lead = item.status == api.DownloadStatus.downloading
        ? SizedBox(
            width: dp(96),
            height: dp(96),
            child: Stack(clipBehavior: Clip.none, children: [
              art,
              Positioned(
                left: dp(-12),
                top: dp(-12),
                // The ring fills as the song comes down.
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: progress),
                  duration: SereneMotion.colour,
                  curve: SereneMotion.expoOut,
                  builder: (_, v, _) => CustomPaint(size: Size.square(dp(120)), painter: _DlRing(v)),
                ),
              ),
            ]),
          )
        : art;

    final row = Container(
      constraints: BoxConstraints(minHeight: dp(smart && done ? 170 : 120)),
      child: Row(children: [
        lead,
        SizedBox(width: dp(28)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(info?.$1 ?? '...', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            Padding(padding: EdgeInsets.only(top: dp(2)), child: sub),
            if (smart && done)
              Padding(
                padding: EdgeInsets.only(top: dp(10)),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    height: dp(52),
                    padding: EdgeInsets.symmetric(horizontal: dp(22)),
                    decoration: BoxDecoration(color: SereneColors.fill, borderRadius: BorderRadius.circular(dp(26))),
                    child: Center(widthFactor: 1, child: Text('Added by smart downloads', style: TextStyle(fontFamily: SereneType.family, fontSize: dp(28), color: SereneColors.ink2))),
                  ),
                ),
              ),
          ]),
        ),
        SizedBox(width: dp(16)),
        select
            ? Container(
                width: dp(88),
                height: dp(88),
                decoration: BoxDecoration(shape: BoxShape.circle, color: picked ? SereneColors.amber : SereneColors.surface),
                child: Center(child: SereneIcon(SereneIcons.check, size: dp(40), color: picked ? SereneColors.ground : SereneColors.ink3)),
              )
            : MkPress(
                onTap: onRemove,
                child: Semantics(
                  label: 'Remove download',
                  button: true,
                  child: Container(
                    width: dp(88),
                    height: dp(88),
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface),
                    child: Center(child: SereneIcon(SereneIcons.minus, size: dp(40), color: SereneColors.ink2)),
                  ),
                ),
              ),
      ]),
    );
    return select ? MkPress(onTap: onPick, scale: 0.99, child: row) : row;
  }
}

/// Ring round a cover (120 box): ink 14 % track and an amber round-capped arc, 6 px.
class _DlRing extends CustomPainter {
  _DlRing(this.p);
  final double p;
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 120;
    final c = size.center(Offset.zero);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6 * k
      ..strokeCap = StrokeCap.round
      ..color = SereneColors.ink14;
    canvas.drawCircle(c, 56 * k, paint);
    canvas.drawArc(Rect.fromCircle(center: c, radius: 56 * k), -math.pi / 2, 2 * math.pi * p, false, paint..color = SereneColors.amber);
  }

  @override
  bool shouldRepaint(_DlRing o) => o.p != p;
}
