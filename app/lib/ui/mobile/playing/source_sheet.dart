import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' as api show HealthStatus;
import 'package:serene_music/core/bridge/bridge.dart' show StreamCandidate;
import 'package:serene_music/design/design.dart';

import 'car_mode.dart' show PxSheet;
import 'icons.dart';
import 'parts.dart';
import 'playing_backend.dart';

final _sourceInfoProvider = FutureProvider.autoDispose<Map<String, SourceInfo>>(
  (ref) => ref.watch(playingBackendProvider).sourceInfo(),
);

/// "This doesn't sound right?": other versions of the song from the sources.
class SourceSheet extends ConsumerWidget {
  const SourceSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = snapshotOf(ref).track;
    final list = ref.watch(candidatesProvider);
    final infos = ref.watch(_sourceInfoProvider).value ?? const <String, SourceInfo>{};
    final backend = ref.read(playingBackendProvider);
    final items = list.value;

    Future<void> done() async => ref.invalidate(candidatesProvider);

    return PxSheet(
      title: 'This doesn\'t sound right?',
      subtitle: t == null ? null : 'Other versions of ${t.title} · ${t.artistDisplay}',
      scrollable: true,
      child: Padding(
        padding: EdgeInsets.only(top: dp(40)),
        child: items == null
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
                            await backend.clearStreamPick(items[i].trackId);
                          } else {
                            await backend.pickStream(items[i].trackId, items[i].pluginId, items[i].sourceRef);
                          }
                          await done();
                        },
                      ),
                    ],
                    SizedBox(height: dp(40)),
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: dp(20)),
                      child: Row(children: [
                        PIcon(PIcons.bookmark, size: dp(44), color: SereneColors.amber),
                        SizedBox(width: dp(20)),
                        Expanded(child: Text('Serene remembers your choice for this song, on every device.', style: SereneType.meta)),
                      ]),
                    ),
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
    final dur = c.durationMs == null ? null : formatClock(Duration(milliseconds: c.durationMs!.toInt()));
    final sub = [?dur, if (c.label.isNotEmpty) c.label, if (health == api.HealthStatus.slow) 'slow', if (health == api.HealthStatus.down) 'source down'].join(' · ');
    return Opacity(
      opacity: health == api.HealthStatus.down ? 0.5 : 1,
      child: Semantics(
        button: true,
        selected: c.picked,
        child: PressableSurface(
          onTap: onTap,
          color: SereneColors.surface,
          borderColor: c.picked ? SereneColors.amber : null,
          borderWidth: dp(3),
          padding: EdgeInsets.fromLTRB(dp(44), dp(12), dp(40), dp(12)),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: dp(96)),
            child: Row(children: [
              Container(width: dp(24), height: dp(24), decoration: BoxDecoration(shape: BoxShape.circle, color: dot)),
              SizedBox(width: dp(28)),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.rich(
                    TextSpan(children: [
                      TextSpan(text: info?.name ?? c.pluginId),
                      if (c.picked) TextSpan(text: ' · playing', style: SereneType.meta.copyWith(color: SereneColors.amber)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.row,
                  ),
                  Padding(padding: EdgeInsets.only(top: dp(2)), child: Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta)),
                ]),
              ),
              SizedBox(width: dp(28)),
              Container(
                width: dp(60),
                height: dp(60),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: c.picked ? SereneColors.amber : null,
                  border: c.picked ? null : Border.all(color: SereneColors.outline, width: dp(4)),
                ),
                child: c.picked ? PIcon(PIcons.check, size: dp(36), color: SereneColors.ground) : null,
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
