/// "Downloading now": the songs that are waiting or coming down, live from the core's
/// download events, for the top of You > Downloads. Up to 16 run at once, so the
/// section shows a few and opens a full page for the rest.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/bridge/bridge.dart' as api;
import '../../../core/desktop/device_word.dart';
import '../../../design/design.dart';
import 'downloads_list_page.dart';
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

/// A song that could not be downloaded, and why (the core's own words).
typedef FailedDownload = ({String trackId, String? error});

/// Why a download failed, in a few plain words.
String downloadFailure(String? error) {
  final e = (error ?? '').toLowerCase();
  if (e.isEmpty) return "It didn't download";
  if (e.contains('source refused')) return 'The source refused it';
  if (e.contains('free space') || e.contains('no space') || e.contains('disk is full') || e.contains('not enough space')) return 'No space left on this $deviceWord';
  if (e.contains('no source')) return 'No source has this song';
  if (e.contains('instead of a song')) return "The source didn't send a song";
  if (e.contains('ended early')) return 'The download was cut off';
  if (e.contains('server answered')) return "The source isn't working right now";
  if (e.contains('storage error')) return "Couldn't save it on this $deviceWord";
  if (e.contains('network') || e.contains('timed out') || e.contains('timeout') || e.contains('connect')) return 'The connection dropped';
  return "It didn't download";
}

class NowState {
  const NowState(this.items, {this.paused = false, this.failed = const []});

  /// Songs that could not be downloaded, the newest first.
  final List<FailedDownload> failed;

  /// Downloading songs first, then the waiting ones, each in the order they arrived.
  final List<NowDownload> items;

  /// Downloads are paused as a whole.
  final bool paused;
}

/// Seeds from the core's list (so songs queued before the app opened show) and then follows
/// the live events: queued or waiting means waiting, progress sets the bytes,
/// done and removed make the song leave, failed moves it to the failed ones.
class DownloadingNowNotifier extends Notifier<NowState> {
  final _items = <String, NowDownload>{};
  final _failed = <String, String?>{};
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
      int when(api.DownloadItem d) => (d.completedAt ?? d.requestedAt).toInt();
      final failed = [for (final d in all) if (d.status == api.DownloadStatus.failed) d]..sort((a, b) => when(a).compareTo(when(b)));
      for (final d in failed) {
        _failed[d.trackId] = d.lastError;
      }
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
    if (e.kind != api.DownloadEventKind.storage) _failed.remove(id);
    switch (e.kind) {
      case api.DownloadEventKind.queued || api.DownloadEventKind.waiting:
        _items[id] = NowDownload(id, paused: _items[id]?.paused ?? false);
      case api.DownloadEventKind.progress:
        final total = e.bytesTotal?.toInt() ?? 0;
        final done = e.bytesDone?.toInt() ?? 0;
        _items[id] = NowDownload(id, downloading: true, progress: total > 0 ? (done / total).clamp(0.0, 1.0) : null);
      case api.DownloadEventKind.failed:
        _items.remove(id);
        _failed[id] = e.error;
      case api.DownloadEventKind.done || api.DownloadEventKind.removed:
        _items.remove(id);
      case api.DownloadEventKind.storage:
        break;
    }
  }

  void _emit() {
    if (!_alive) return;
    final all = _items.values.toList();
    state = NowState([...all.where((d) => d.downloading), ...all.where((d) => !d.downloading)], paused: _paused && all.isNotEmpty, failed: [
      for (final f in _failed.entries.toList().reversed) (trackId: f.key, error: f.value),
    ]);
  }

  /// Tries a failed song again. True when it now waits for Wi-Fi.
  Future<bool> retry(String trackId) async => (await _b.retryDownload(trackId)).needsMobileConfirmation;

  /// Forgets a failed song.
  Future<void> dismiss(String trackId) async {
    final was = _failed.containsKey(trackId), error = _failed.remove(trackId);
    _emit();
    try {
      await _b.removeDownload(trackId);
    } catch (_) {
      if (was) _failed[trackId] = error;
      _emit();
      rethrow;
    }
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

/// Failed songs shown before "Show all".
const failedPreviewRows = 3;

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
      child: items.isEmpty && s.failed.isEmpty
          ? const SizedBox(width: double.infinity)
          : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (items.isNotEmpty) ...[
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
              ],
              if (s.failed.isNotEmpty) ...[
                MkLabel("Couldn't download · ${s.failed.length}", top: 14, bottom: 10, bold: true),
                MkGroup(children: [
                  for (final f in s.failed.take(failedPreviewRows)) _FailedRow(key: ValueKey('failed:${f.trackId}'), item: f),
                  if (s.failed.length > failedPreviewRows)
                    MkNav(key: const Key('showAllFailed'), title: 'Show all ${s.failed.length}', onTap: () => pushYou(context, const DownloadsListPage())),
                ]),
              ],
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

class _FailedRow extends ConsumerWidget {
  const _FailedRow({super.key, required this.item});
  final FailedDownload item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(songCoverProvider(item.trackId)).value;
    final n = ref.read(downloadingNowProvider.notifier);
    double r(double v) => SereneFit.realDp(context, v);
    return Container(
      constraints: BoxConstraints(minHeight: r(SereneSizes.rowH)),
      padding: EdgeInsets.symmetric(horizontal: r(SereneSizes.gutter), vertical: r(SereneSizes.gapInside)),
      child: Row(children: [
        SongCoverArt(track: track, size: r(SereneSizes.rowCover)),
        SizedBox(width: r(SereneSizes.rowGap)),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(track?.title ?? 'Getting the song name', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
            Padding(padding: EdgeInsets.only(top: r(2)), child: Text(downloadFailure(item.error), maxLines: 2, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
          ]),
        ),
        SizedBox(width: r(SereneSizes.gapInside)),
        IconCircleButton(
          key: Key('retryNow:${item.trackId}'),
          icon: SereneIcons.refresh,
          surface: true,
          tooltip: 'Retry',
          onPressed: () => guarded(context, () async {
            final waits = await n.retry(item.trackId);
            if (waits && context.mounted) showSereneMessage(context, 'Connect to Wi-Fi to retry this song');
          }),
        ),
        SizedBox(width: r(SereneSizes.gapInside)),
        IconCircleButton(
          key: Key('dismissFailed:${item.trackId}'),
          icon: SereneIcons.close,
          surface: true,
          tooltip: 'Take off this list',
          onPressed: () => guarded(context, () => n.dismiss(item.trackId)),
        ),
      ]),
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
