/// Share lyrics as a calm card (#40): pick up to five lines, see the card,
/// then share it as a picture or copy the words.
library;

import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/core/bridge/bridge.dart' show Lyrics, Track;
import 'package:serene_music/design/design.dart';
import 'package:serene_music/ui/mobile/extras/share/share_actions.dart';

import 'covers.dart' show coverLookReadyProvider, lookFor;

/// Most lines one card can carry.
const lyricsShareMaxLines = 5;

/// Hands the finished card to the phone's share sheet. [caption] is
/// "Title · Artist". Tests override [lyricsSharerProvider] with a fake.
typedef LyricsSharer = Future<void> Function(Uint8List png, String caption);

/// Default: the existing [ShareActions] (writes a temp PNG, opens the share sheet).
final lyricsSharerProvider = Provider<LyricsSharer>((ref) {
  return (png, caption) => ref.read(shareActionsProvider).shareImage(png, subject: caption);
});

/// Puts text on the clipboard. Tests override it.
final lyricsCopierProvider = Provider<Future<void> Function(String)>((ref) {
  return (text) => ref.read(shareActionsProvider).copy(text);
});

/// The lines you can pick from: synced lines, else the plain text, with
/// blank lines left out.
List<String> shareableLines(Lyrics l) {
  final raw = l.synced.isNotEmpty ? [for (final s in l.synced) s.text] : (l.plain ?? '').split('\n');
  return [for (final t in raw) if (t.trim().isNotEmpty) t.trim()];
}

/// Opens the full-screen line picker for [track]'s [lyrics]. [ref] is the
/// caller's, used to reach the same providers as the screen that opened it.
Future<void> openLyricsShare(BuildContext context, WidgetRef ref, Track track, Lyrics lyrics) {
  final container = ProviderScope.containerOf(context);
  return Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      settings: const RouteSettings(name: 'LyricsSharePage'),
      fullscreenDialog: true,
      builder: (_) => UncontrolledProviderScope(
        container: container,
        child: LyricsSharePage(track: track, lines: shareableLines(lyrics)),
      ),
    ),
  );
}

class LyricsSharePage extends ConsumerStatefulWidget {
  const LyricsSharePage({super.key, required this.track, required this.lines});
  final Track track;
  final List<String> lines;

  @override
  ConsumerState<LyricsSharePage> createState() => _LyricsSharePageState();
}

class _LyricsSharePageState extends ConsumerState<LyricsSharePage> {
  final _picked = <int>{};
  final _cardKey = GlobalKey();
  bool _busy = false;
  bool _copied = false;
  String? _note;

  List<String> get _chosen => [for (final i in (_picked.toList()..sort())) widget.lines[i]];
  String get _caption => '${widget.track.title} · ${widget.track.artistDisplay}';

  void _toggle(int i) {
    setState(() {
      _copied = false;
      _note = null;
      if (!_picked.remove(i)) {
        if (_picked.length >= lyricsShareMaxLines) {
          _note = 'Up to $lyricsShareMaxLines lines on a card.';
          return;
        }
        _picked.add(i);
      }
    });
  }

  Future<void> _copy() async {
    await ref.read(lyricsCopierProvider)('${_chosen.join('\n')}\n\n$_caption');
    if (mounted) setState(() => _copied = true);
  }

  Future<void> _share() async {
    if (_picked.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _note = null;
    });
    try {
      final boundary = _cardKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1080 / _LyricCard.side);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await ref.read(lyricsSharerProvider)(data!.buffer.asUint8List(), _caption);
    } catch (_) {
      if (mounted) setState(() => _note = "Couldn't make the card. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(coverLookReadyProvider);
    final look = lookFor(widget.track);
    final has = _picked.isNotEmpty;
    return Scaffold(
      backgroundColor: SereneColors.ground,
      body: DecoratedBox(
        decoration: BoxDecoration(gradient: SereneColors.tintTop(look.tint)),
        child: SafeArea(
          child: Column(children: [
            SizedBox(
              height: 64,
              child: Row(children: [
                Semantics(
                  button: true,
                  label: 'Close',
                  excludeSemantics: true,
                  child: InkResponse(
                    onTap: () => Navigator.of(context).maybePop(),
                    radius: 28,
                    child: const SizedBox(width: 64, height: 64, child: Center(child: SereneIcon(SereneIcons.close, size: 26, color: SereneColors.ink))),
                  ),
                ),
                Expanded(child: Text('Share lyrics', style: SereneType.section)),
                Padding(
                  padding: EdgeInsets.only(right: dp(60)),
                  child: Text('${_picked.length} of $lyricsShareMaxLines', key: const ValueKey('share-count'), style: SereneType.caption),
                ),
              ]),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(dp(60), 0, dp(60), dp(20)),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(_note ?? 'Tap the lines you want on the card.', style: SereneType.caption.copyWith(color: _note == null ? SereneColors.ink2 : SereneColors.amber)),
              ),
            ),
            Expanded(
              child: ListView.builder(
                padding: EdgeInsets.symmetric(horizontal: dp(30)),
                itemCount: widget.lines.length,
                itemBuilder: (context, i) {
                  final on = _picked.contains(i);
                  return Semantics(
                    button: true,
                    selected: on,
                    label: widget.lines[i],
                    excludeSemantics: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: SerenePressable(
                          key: ValueKey('share-line-$i'),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          color: on ? SereneColors.amberSoft : SereneColors.transparent,
                          pressedColor: on ? SereneColors.amberSoft : SereneColors.surface2,
                          onTap: () => _toggle(i),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 56),
                            child: Padding(
                              padding: EdgeInsets.symmetric(horizontal: dp(30), vertical: 12),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Text(
                                  widget.lines[i],
                                  style: SereneType.rowStrong.copyWith(color: on ? SereneColors.amber : SereneColors.ink70),
                                ),
                              ),
                            ),
                          ),
                      ),
                    ),
                  );
                },
              ),
            ),
            AnimatedSize(
              duration: SereneMotion.short,
              curve: SereneMotion.move,
              child: has
                  ? Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: SizedBox(
                        height: 150,
                        width: 150,
                        child: FittedBox(
                          child: RepaintBoundary(
                            key: _cardKey,
                            child: _LyricCard(track: widget.track, lines: _chosen),
                          ),
                        ),
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(dp(60), 12, dp(60), 16),
              child: Row(children: [
                Expanded(child: _Action(label: _copied ? 'Copied' : 'Copy text', onTap: has ? _copy : null, filled: false)),
                const SizedBox(width: 12),
                Expanded(child: _Action(label: 'Share', onTap: has && !_busy ? _share : null, filled: true)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.label, required this.onTap, required this.filled});
  final String label;
  final VoidCallback? onTap;
  final bool filled;

  @override
  Widget build(BuildContext context) =>
      SerenePillButton(label: label, kind: filled ? ButtonKind.primary : ButtonKind.secondary, expand: true, onPressed: onTap);
}

/// The square card, laid out at [side] logical pixels and saved at 1080.
class _LyricCard extends StatelessWidget {
  const _LyricCard({required this.track, required this.lines});
  final Track track;
  final List<String> lines;

  static const side = 360.0;

  @override
  Widget build(BuildContext context) {
    final look = lookFor(track);
    final size = lines.length <= 2 ? 30.0 : (lines.length == 3 ? 26.0 : 22.0);
    return SizedBox(
      width: side,
      height: side,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: look.calmBase,
          gradient: RadialGradient(
            center: const Alignment(-0.8, -0.9),
            radius: 1.3,
            colors: [look.calmBlobs[0].withValues(alpha: 0.75), look.calmBase],
          ),
        ),
        child: Stack(children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.9, 1.0),
                  radius: 1.0,
                  colors: [look.calmBlobs[3].withValues(alpha: 0.55), SereneColors.transparent],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 32, 28, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    lines.join('\n'),
                    style: SereneType.lyrics.copyWith(fontSize: size, height: 1.22, shadows: [Shadow(color: SereneColors.calmTextShadow, blurRadius: 12)]),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(
                  child: Text(
                    '${track.title} · ${track.artistDisplay}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: SereneType.meta.copyWith(fontSize: 12, color: SereneColors.ink70),
                  ),
                ),
                const SereneLogo(size: 18, semanticLabel: null),
                const SizedBox(width: 6),
                Text('Serene', style: SereneType.wordmark.copyWith(fontSize: 14, letterSpacing: -0.5)),
              ]),
            ]),
          ),
        ]),
      ),
    );
  }
}
