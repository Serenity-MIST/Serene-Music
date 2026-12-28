import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api show HealthStatus;
import 'package:serene_music/core/bridge/bridge.dart' show StreamCandidate, Track;
import 'package:serene_music/design/design.dart';

import 'car_mode.dart' show PxSheet;
import 'icons.dart';
import 'parts.dart';
import 'playing_backend.dart';

final _sourceInfoProvider = FutureProvider.autoDispose<Map<String, SourceInfo>>(
  (ref) => ref.watch(playingBackendProvider).sourceInfo(),
);

/// "This doesn't sound right?": other versions of a song from the sources: of
/// [track], or of the song playing now.
class SourceSheet extends ConsumerWidget {
  const SourceSheet({super.key, this.track, this.title = 'This doesn\'t sound right?', this.onPicked});

  final Track? track;
  final String title;

  /// Runs once a version is chosen, and closes the sheet.
  final VoidCallback? onPicked;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = track ?? snapshotOf(ref).track;
    final list = t == null ? const AsyncData(<StreamCandidate>[]) : ref.watch(candidatesProvider(t.id));
    final infos = ref.watch(_sourceInfoProvider).value ?? const <String, SourceInfo>{};
    final wrong = t == null ? 0 : ref.watch(wrongSongCountProvider(t.id)).value ?? 0;
    final backend = ref.read(playingBackendProvider);
    final raw = list.value;
    // The version playing now first, the rest in core order.
    final items = raw == null ? null : [...raw.where((c) => c.playing), ...raw.where((c) => !c.playing)];

    Future<bool> tryIt(Future<void> Function() f) async {
      try {
        await f();
        return true;
      } catch (_) {
        if (context.mounted) showSereneMessage(context, "Couldn't change that. Try again.");
        return false;
      }
    }

    // The sheet may be closed by the time the choice is saved; what it showed is still old.
    final all = ProviderScope.containerOf(context, listen: false);
    Future<void> done() async {
      if (t == null) return;
      all.invalidate(candidatesProvider(t.id));
      all.invalidate(wrongSongCountProvider(t.id));
    }

    return PxSheet(
      title: title,
      subtitle: t == null ? null : 'Other versions of ${t.title} · ${t.artistDisplay}',
      scrollable: true,
      child: Padding(
        padding: EdgeInsets.only(top: dp(40)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          items == null
              ? Padding(
                  padding: EdgeInsets.symmetric(vertical: dp(60)),
                  child: Center(child: Text(list.hasError ? 'Couldn\'t look for other versions' : 'Looking', style: SereneType.meta)),
                )
              : items.isEmpty
                  ? Padding(
                      padding: EdgeInsets.symmetric(vertical: dp(60)),
                      child: Center(child: Text('No other versions found', style: SereneType.meta)),
                    )
                  : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      for (var i = 0; i < items.length; i++) ...[
                        if (i > 0) SizedBox(height: dp(18)),
                        _CandidateRow(
                          c: items[i],
                          info: infos[items[i].pluginId],
                          onTap: () async {
                            // Tapping the ticked version again goes back to automatic.
                            if (items[i].picked) {
                              if (!await tryIt(() => backend.clearStreamPick(items[i].trackId))) return;
                            } else {
                              if (!await tryIt(() => backend.pickStream(items[i].trackId, items[i].pluginId, items[i].sourceRef))) return;
                              if (onPicked case final picked?) {
                                if (context.mounted) Navigator.of(context).pop();
                                return picked();
                              }
                            }
                            await done();
                          },
                        ),
                      ],
                      SizedBox(height: dp(40)),
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: dp(20)),
                        child: Row(children: [
                          PIcon(PIcons.bookmark, size: dp(44), color: SereneColors.on),
                          SizedBox(width: dp(20)),
                          Expanded(child: Text('Serene remembers your choice for this song, on every device.', style: SereneType.meta)),
                        ]),
                      ),
                    ]),
          if (t != null && wrong > 0) ...[
            SizedBox(height: dp(30)),
            Center(
              child: SecondaryButton(
                key: const ValueKey('source-forget-wrong'),
                label: 'Undo wrong marks ($wrong)',
                small: true,
                onPressed: () async {
                  if (await tryIt(() => backend.forgetWrongSongs(t.id))) await done();
                },
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({required this.c, required this.info, required this.onTap});
  final StreamCandidate c;
  final SourceInfo? info;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final health = info?.health ?? api.HealthStatus.unknown;
    final dot = switch (health) {
      api.HealthStatus.working => SereneColors.ok,
      api.HealthStatus.slow => SereneColors.warn,
      api.HealthStatus.down => SereneColors.bad,
      api.HealthStatus.unknown => SereneColors.ink3,
    };
    // The label is the whole line ("Serene DLP · Official audio · 4:41"); the
    // source's name only stands in when it is empty. Health words show only when relevant.
    // The length is the one part that differs between versions, so it gets its own
    // column; a " · m:ss" tail on the label would show it twice, so it is cut off.
    final tail = RegExp(r' · (\d+:\d{2}(?::\d{2})?)$').firstMatch(c.label);
    final label = tail == null ? c.label : c.label.substring(0, tail.start);
    final title = label.isNotEmpty ? label : (info?.name ?? c.pluginId);
    final length = c.durationMs != null ? sereneDuration(Duration(milliseconds: c.durationMs!.toInt())) : tail?.group(1);
    final healthWords = switch (health) {
      api.HealthStatus.slow => 'slow',
      api.HealthStatus.down => 'source down',
      _ => null,
    };
    final hasSub = healthWords != null || c.picked || c.playing;
    return Opacity(
      opacity: health == api.HealthStatus.down ? 0.5 : 1,
      child: Semantics(
        button: true,
        selected: c.playing,
        child: PressableSurface(
          onTap: onTap,
          color: SereneColors.surface,
          borderColor: c.playing ? SereneColors.on : null,
          borderWidth: dp(3),
          padding: EdgeInsets.fromLTRB(dp(44), dp(12), dp(40), dp(12)),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(dp(96), SereneFit.realDp(context, SereneSizes.rowH))),
            child: Row(children: [
              Container(width: dp(24), height: dp(24), decoration: BoxDecoration(shape: BoxShape.circle, color: dot)),
              SizedBox(width: dp(28)),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(
                    title,
                    maxLines: 2, // wraps; the row grows to fit
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.row,
                  ),
                  if (hasSub)
                    Padding(
                      padding: EdgeInsets.only(top: dp(2)),
                      // Its own line so it is never cut: "Playing now", then the choice and health notes.
                      child: Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: dp(16), runSpacing: dp(2), children: [
                        if (c.playing) Text('Playing now', key: const ValueKey('source-playing'), style: SereneType.meta.copyWith(color: SereneColors.on)),
                        if (c.picked)
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            PIcon(PIcons.bookmark, size: dp(28), color: SereneColors.on),
                            SizedBox(width: dp(10)),
                            Text('Your choice', style: SereneType.meta),
                          ]),
                        if (healthWords != null) Text(healthWords, style: SereneType.meta),
                      ]),
                    ),
                ]),
              ),
              if (length != null) ...[
                SizedBox(width: dp(20)),
                Text(length, key: const ValueKey('source-length'), textAlign: TextAlign.right, maxLines: 1, style: SereneType.row.copyWith(color: SereneColors.ink2).tabular),
              ],
              SizedBox(width: dp(28)),
              Container(
                width: dp(60),
                height: dp(60),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.playing ? SereneColors.on : null,
                  border: c.playing ? null : Border.all(color: SereneColors.outline, width: dp(4)),
                ),
                child: c.playing ? PIcon(PIcons.check, size: dp(36), color: SereneColors.ground) : null,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
