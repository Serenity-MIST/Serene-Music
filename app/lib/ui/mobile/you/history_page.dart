import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/state/library_changes_provider.dart' show playsChangedProvider;
import '../../../core/state/private_session_provider.dart';
import '../../../design/design.dart';
import '../../../design/desktop/pc_kit.dart';
import 'stats_widgets.dart';
import 'you_backend.dart';
import 'you_common.dart';
import 'you_providers.dart';
import '../../desktop/pages/pc_stats.dart' show PcHistoryBody;

/// Asks before one play is removed from history. True when the person says yes.
Future<bool> confirmRemovePlay(BuildContext context, PlayEntry p) async {
  final yes = await showSereneSheet<bool>(
    context,
    builder: (ctx) => SereneDialogScaffold(
      title: 'Remove from history',
      subtitle: '"${p.title}"\nIt won\'t count in your stats or mixes.',
      actions: [
        SereneDialogAction('Remove from history', () => Navigator.of(ctx).pop(true)),
        SereneDialogAction('Keep it', () => Navigator.of(ctx).pop(false), kind: SereneDialogActionKind.secondary),
      ],
    ),
  );
  return yes ?? false;
}

/// How many plays one page holds.
const historyPageSize = 30;

/// Stats > Listening history: your plays, newest first, loaded a page at a time. Swipe a row left,
/// or press and hold it, to remove that play. "Pause history" is the same switch as Private session.
class HistoryPage extends ConsumerStatefulWidget {
  const HistoryPage({super.key});
  @override
  ConsumerState<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends ConsumerState<HistoryPage> {
  final _plays = <PlayEntry>[];
  final _leaving = <String>{};
  Object? _error;
  bool _loading = true;
  bool _more = false;
  bool _hasMore = true;
  int _gen = 0;

  @override
  void initState() {
    super.initState();
    _load();
    ref.listenManual(playsChangedProvider, (_, _) => _load());
  }

  /// Loads the first page again (a play was saved, or the page just opened).
  Future<void> _load() async {
    final gen = ++_gen;
    try {
      final first = await ref.read(youBackendProvider).recentPlays(limit: historyPageSize);
      if (!mounted || gen != _gen) return;
      setState(() {
        _plays..clear()..addAll(first);
        _hasMore = first.length >= historyPageSize;
        _more = false;
        _error = null;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_more || !_hasMore || _loading || _plays.isEmpty) return;
    final gen = _gen;
    setState(() => _more = true);
    try {
      final next = await ref.read(youBackendProvider).recentPlays(limit: historyPageSize, beforeMs: _plays.last.playedAtMs);
      if (!mounted || gen != _gen) return;
      setState(() {
        final have = _plays.map((p) => p.id).toSet();
        _plays.addAll(next.where((p) => !have.contains(p.id)));
        _hasMore = next.length >= historyPageSize;
        _more = false;
      });
    } catch (e) {
      if (!mounted || gen != _gen) return;
      setState(() {
        _more = false;
      });
      showSereneMessage(context, plainError(e));
    }
  }

  Future<void> _remove(PlayEntry p) async {
    final ok = await guarded(context, () => ref.read(youBackendProvider).deletePlay(p.id), done: 'Removed from your history');
    if (!ok || !mounted) return;
    setState(() => _leaving.add(p.id));
    if (!SereneMotion.reduced(context)) await Future<void>.delayed(SereneMotion.leaveFor(SereneMotion.medium));
    if (!mounted) return;
    setState(() {
      _plays.removeWhere((x) => x.id == p.id);
      _leaving.remove(p.id);
    });
    ref.invalidate(statsProvider);
    ref.invalidate(statsRangeProvider);
    ref.invalidate(playsByDayProvider);
  }

  @override
  Widget build(BuildContext context) {
    final paused = ref.watch(privateSessionProvider).value ?? false;
    final can = ref.watch(youBackendProvider).canDeletePlay;
    if (isDesktop) {
      return PcHistoryBody(
        plays: _plays,
        paused: paused,
        onPause: (v) => guarded(context, () => ref.read(privateSessionProvider.notifier).set(v)),
        onRemove: !can
            ? null
            : (p) async {
                if (await confirmRemovePlay(context, p)) await _remove(p);
              },
        onEnd: _loadMore,
        more: _more,
        instead: _loading
            ? const LoadingSkeleton(caption: 'Loading your history', rows: 5)
            : _plays.isNotEmpty
            ? null
            : _error != null
            ? ErrorState(title: 'Could not load this', message: plainError(_error!), onRetry: _load)
            : const SereneEmptyState(message: 'No plays yet. Play something and it shows up here.'),
      );
    }
    return SereneScaffold(
      tint: SereneColors.tint,
      body: Column(children: [
        SizedBox(height: dp(30)),
        PageHeader(title: 'Listening history', onBack: () => Navigator.of(context).maybePop()),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) {
              if (n.metrics.extentAfter < 600) _loadMore();
              return false;
            },
            child: ListView(
              padding: EdgeInsets.fromLTRB(SereneSpace.gutter, dp(28), SereneSpace.gutter, dp(24)),
              children: [
                SettingsGroup(children: [
                  ToggleRow(
                    title: 'Pause history',
                    subtitle: 'What you play now stays out of history, stats and mixes',
                    icon: SereneIcons.eyeOff,
                    value: paused,
                    onChanged: (v) => guarded(context, () => ref.read(privateSessionProvider.notifier).set(v)),
                  ),
                ]),
                SizedBox(height: pageGap(12)),
                const NoteLine('This is the same switch as Private session in Your data.'),
                SizedBox(height: pageGap(30)),
                Text('Recent plays', style: SereneType.section),
                if (!can) const NoteLine('Removing a single play is not available.'),
                SizedBox(height: pageGap(12)),
                SereneLoading.flag(
                  loading: _loading,
                  builder: (context) {
                    if (_error != null && _plays.isEmpty) {
                      return ErrorState(title: 'Could not load this', message: plainError(_error!), onRetry: _load);
                    }
                    if (_plays.isEmpty) {
                      return const SereneEmptyState(message: 'No plays yet. Play something and it shows up here.');
                    }
                    return Column(children: [
                      for (final p in _plays)
                        _Collapse(
                          key: ValueKey(p.id),
                          gone: _leaving.contains(p.id),
                          child: _PlayRow(play: p, removable: can, onRemove: () => _remove(p)),
                        ),
                      if (_more) Padding(padding: EdgeInsets.all(dp(24)), child: const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))),
                    ]);
                  },
                ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

/// Folds its child away (height and fade) when [gone] turns true.
class _Collapse extends StatelessWidget {
  const _Collapse({super.key, required this.gone, required this.child});
  final bool gone;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = SereneMotion.reduced(context) ? Duration.zero : SereneMotion.leaveFor(SereneMotion.medium);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: gone ? 0 : 1),
      duration: d,
      curve: SereneMotion.leave,
      child: child,
      builder: (context, v, child) => ClipRect(
        child: Align(alignment: Alignment.topCenter, heightFactor: v, child: Opacity(opacity: v, child: child)),
      ),
    );
  }
}

class _PlayRow extends StatelessWidget {
  const _PlayRow({required this.play, required this.removable, required this.onRemove});
  final PlayEntry play;
  final bool removable;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final heard = play.secondsHeard > 0 ? 'played ${sereneDuration(Duration(seconds: play.secondsHeard))} · ' : '';
    final row = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: removable
          ? () async {
              SereneHaptics.dragStart();
              if (await confirmRemovePlay(context, play)) onRemove();
            }
          : null,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.rowH)),
        child: Row(children: [
          statCover(play.artworkUrl, id: play.id),
          SizedBox(width: dp(28)),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(play.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.row),
              if (play.subtitle != null) Text(play.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta),
              Text('$heard${playedAgo(play.playedAtMs)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: SereneType.meta.tabular),
            ]),
          ),
        ]),
      ),
    );
    if (!removable) return row;
    return Dismissible(
      key: ValueKey('dismiss:${play.id}'),
      direction: DismissDirection.endToStart,
      background: Container(alignment: Alignment.centerRight, padding: EdgeInsets.only(right: dp(44)), child: SereneIcon(SereneIcons.close, size: dp(44), color: SereneColors.ink2)),
      confirmDismiss: (_) async {
        SereneHaptics.tick();
        final yes = await confirmRemovePlay(context, play);
        if (yes) onRemove();
        // The row folds away after the core removes it, so it is not dismissed here.
        return false;
      },
      child: row,
    );
  }
}

/// "Just now", "5 min ago", "3 h ago", "2 d ago".
String playedAgo(int ms, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(ms));
  if (d.inMinutes < 1) return 'Just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} d ago';
}
