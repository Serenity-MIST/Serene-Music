/// "Downloading now": the songs that are waiting or coming down, live from the core's
/// download events, for the top of You > Downloads. Up to 16 run at once, so the
/// section shows a few and opens a full page for the rest.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'playback_page.dart' show MkGroup, MkLabel, MkNav, MkPage;
import 'song_cover.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// One song that is waiting or downloading. [progress] is 0 to 1 while it is coming down
/// (null while waiting, or while the size is not known yet).
class NowDownload {
  const NowDownload(this.trackId, {this.downloading = false, this.progress, this.paused = false});
  final String trackId;
  final bool downloading;
  final double? progress;
  final bool paused;

  NowDownload withPaused(bool p) => NowDownload(trackId, downloading: downloading, progress: progress, paused: p);
}

class NowState {
  const NowState(this.items, {this.paused = false});

  /// Downloading songs first, then the waiting ones, each in the order they arrived.
  final List<NowDownload> items;

  /// Downloads are paused as a whole.
  final bool paused;
}

/// Seeds from the core's list (so songs queued before the app opened show) and then follows
/// the live events: queued or waiting means waiting, progress sets the bytes,
/// done, failed and removed make the song leave.
class DownloadingNowNotifier extends Notifier<NowState> {
  final _items = <String, NowDownload>{};
  StreamSubscription<api.DownloadEvent>? _sub;
  bool _alive = true;
  bool _seeded = false;
  bool _paused = false;
  final _early = <api.DownloadEvent>[];

  YouBackend get _b => ref.read(youBackendProvider);

  @override
  NowState build() {
    _alive = true;
    ref.onDispose(() {
      _alive = false;
      _sub?.cancel();
    });
    try {
      _sub = _b.downloadEvents().listen(
        (e) {
          if (!_seeded) {
            _early.add(e);
          } else {
            _apply(e);
            _emit();
          }
        },
        onError: (Object _) {},
      );
    } catch (_) {
      // No core (tests, start-up): the list below is all there is.
    }
    unawaited(_seed());
    return const NowState([]);
  }

  Future<void> _seed() async {
    try {
      final all = await _b.listDownloads();
      for (final d in all) {
        final live = switch (d.status) {
          api.DownloadStatus.queued || api.DownloadStatus.waitingWifi || api.DownloadStatus.downloading || api.DownloadStatus.paused => true,
          _ => false,
        };
        if (!live) continue;
        if (d.status == api.DownloadStatus.paused) _paused = true;
        final total = d.bytesTotal?.toInt() ?? 0;
        final isDown = d.status == api.DownloadStatus.downloading;
        _items.putIfAbsent(
          d.trackId,
          () => NowDownload(
            d.trackId,
            downloading: isDown,
            progress: isDown && total > 0 ? (d.bytesDone.toInt() / total).clamp(0.0, 1.0) : null,
            paused: d.status == api.DownloadStatus.paused,
          ),
        );
      }
    } catch (_) {
      // Could not read the list: only live events then.
    }
    if (!_alive) return;
    _seeded = true;
    for (final e in _early) {
      _apply(e);
    }
    _early.clear();
    _emit();
  }

  void _apply(api.DownloadEvent e) {
    final id = e.trackId;
    if (id == null) return;
    switch (e.kind) {
      case api.DownloadEventKind.queued || api.DownloadEventKind.waiting:
        _items[id] = NowDownload(id, paused: _items[id]?.paused ?? false);
      case api.DownloadEventKind.progress:
        final total = e.bytesTotal?.toInt() ?? 0;
        final done = e.bytesDone?.toInt() ?? 0;
        _items[id] = NowDownload(id, downloading: true, progress: total > 0 ? (done / total).clamp(0.0, 1.0) : null);
      case api.DownloadEventKind.done || api.DownloadEventKind.failed || api.DownloadEventKind.removed:
        _items.remove(id);
      case api.DownloadEventKind.storage:
        break;
    }
  }

  void _emit() {
    if (!_alive) return;
    final all = _items.values.toList();
    state = NowState([...all.where((d) => d.downloading), ...all.where((d) => !d.downloading)], paused: _paused && all.isNotEmpty);
  }

  /// Stops one song. It leaves the list straight away.
  Future<void> cancel(String trackId) async {
    _items.remove(trackId);
    _emit();
    try {
      await _b.cancelDownload(trackId);
    } catch (_) {
      // The core's own event settles the list either way.
    }
  }

  void _setPaused(bool p) {
    _paused = p;
    for (final k in _items.keys.toList()) {
      _items[k] = _items[k]!.withPaused(p);
    }
    _emit();
  }

  /// Pauses every download, or lets them carry on.
  Future<void> togglePause() async {
    final pause = !state.paused;
    _setPaused(pause);
    try {
      pause ? await _b.pauseDownloads() : await _b.resumeDownloads();
    } catch (_) {
      _setPaused(!pause);
    }
  }
}

final downloadingNowProvider = NotifierProvider.autoDispose<DownloadingNowNotifier, NowState>(DownloadingNowNotifier.new);

/// Rows shown in the section before "Show all".
const nowPreviewRows = 5;

/// The group at the top of the Downloads page. It takes no space when nothing is waiting or downloading.
class DownloadingNowSection extends ConsumerWidget {
  const DownloadingNowSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(downloadingNowProvider);
    final items = s.items;
    final shown = items.take(nowPreviewRows).toList();
    return AnimatedSize(
      duration: SereneMotion.medium,
      curve: SereneMotion.enter,
      alignment: Alignment.topCenter,
      child: items.isEmpty
          ? const SizedBox(width: double.infinity)
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _Header(count: items.length, paused: s.paused, onToggle: () => ref.read(downloadingNowProvider.notifier).togglePause()),
              MkGroup(children: [
                for (final d in shown) _NowRow(key: ValueKey(d.trackId), item: d),
                if (items.length > shown.length)
                  MkNav(
                    key: const Key('showAllDownloading'),
                    title: 'Show all ${items.length}',
                    onTap: () => pushYou(context, const DownloadingNowPage()),
                  ),
              ]),
              SizedBox(height: dp(8)),
            ]),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.count, required this.paused, required this.onToggle});
  final int count;
  final bool paused;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) => Row(children: [
    Expanded(child: MkLabel('Downloading now · $count', top: 14, bottom: 10, bold: true)),
    Padding(
      padding: EdgeInsets.only(right: dp(20)),
      child: SereneTextButton(paused ? 'Resume all' : 'Pause all', key: const Key('pauseAllDownloads'), onPressed: onToggle, strong: false),
    ),
  ]);
}

/// Every waiting or downloading song, when there are more than the section shows.
class DownloadingNowPage extends ConsumerWidget {
  const DownloadingNowPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(downloadingNowProvider);
    return MkPage(
      title: 'Downloading now',
      children: [
        if (s.items.isEmpty)
          const SereneEmptyState(message: 'Nothing is downloading right now.')
        else ...[
          _Header(count: s.items.length, paused: s.paused, onToggle: () => ref.read(downloadingNowProvider.notifier).togglePause()),
          MkGroup(children: [for (final d in s.items) _NowRow(key: ValueKey(d.trackId), item: d)]),
        ],
      ],
    );
  }
}

class _NowRow extends ConsumerWidget {
  const _NowRow({super.key, required this.item});
  final NowDownload item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(songCoverProvider(item.trackId)).value;
    double r(double v) => SereneFit.realDp(context, v);
    final pct = item.progress == null ? null : (item.progress! * 100).round();
    final label = item.paused
        ? 'Paused'
        : item.downloading
        ? (pct == null ? 'Starting' : '$pct%')
        : 'Waiting';
    final fraction = item.downloading && !item.paused ? (item.progress ?? 0.0) : 0.0;
    final title = track?.title ?? 'Getting the song name';
    final artist = track?.artistDisplay ?? '';

    return SereneRise(
      rise: 6,
      child: Container(
        constraints: BoxConstraints(minHeight: r(SereneSizes.rowH)),
        padding: EdgeInsets.symmetric(horizontal: r(SereneSizes.gutter), vertical: r(SereneSizes.gapInside)),
        child: Row(children: [
          SongCoverArt(track: track, size: r(SereneSizes.rowCover)),
          SizedBox(width: r(SereneSizes.rowGap)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              SereneMarquee(title, style: track == null ? SereneType.row.copyWith(color: SereneColors.ink3) : SereneType.row),
              Padding(
                padding: EdgeInsets.only(top: r(2)),
                child: Row(children: [
                  Expanded(child: Text(artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
                  SizedBox(width: r(10)),
                  SereneFitLabel(label, textAlign: TextAlign.end, style: SereneType.meta.copyWith(color: item.downloading && !item.paused ? SereneColors.amber : SereneColors.ink2)),
                ]),
              ),
              SizedBox(height: r(8)),
              _Bar(fraction: fraction),
            ]),
          ),
          SizedBox(width: r(SereneSizes.gapInside)),
          IconCircleButton(
            key: Key('cancel:${item.trackId}'),
            icon: SereneIcons.close,
            surface: true,
            tooltip: 'Cancel download',
            onPressed: () => ref.read(downloadingNowProvider.notifier).cancel(item.trackId),
          ),
        ]),
      ),
    );
  }
}

/// A thin amber bar on a quiet track; the fill eases to each new value.
class _Bar extends StatelessWidget {
  const _Bar({required this.fraction});
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final h = SereneFit.realDp(context, 4);
    return ClipRRect(
      borderRadius: BorderRadius.circular(h),
      child: Container(
        height: h,
        color: SereneColors.ink14,
        alignment: Alignment.centerLeft,
        child: AnimatedFractionallySizedBox(
          duration: SereneMotion.fast,
          widthFactor: fraction.clamp(0.0, 1.0),
          heightFactor: 1,
          child: const ColoredBox(color: SereneColors.amber),
        ),
      ),
    );
  }
}
