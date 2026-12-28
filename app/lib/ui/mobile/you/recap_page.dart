import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:serene_music/design/theme/skin.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../core/desktop/desktop.dart';
import '../../../core/bridge/bridge.dart' as api;
import '../../../design/design.dart';
import 'recap_audio.dart';
import 'recap_story.dart';
import 'year_in_music_data.dart';
import 'you_common.dart';
import 'you_providers.dart';

/// How long one card stays before the story moves on.
const storyCardTime = Duration(seconds: 9);

/// "Your year in music": the last 12 months as a story you tap through. Tap the right side
/// for the next card, the left side for the one before, press and hold to pause.
class RecapPage extends ConsumerWidget {
  /// [year] is kept so old callers still compile; the story always covers the last 12 months.
  const RecapPage({super.key, int? year, this.guessFirst = true, this.allTime = false});

  /// Cover the whole history instead of the last 12 months.
  final bool allTime;

  /// Start on the "Guess first" card (when there are enough artists to guess from).
  final bool guessFirst;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(yearInMusicProvider(allTime));
    void close() => Navigator.of(context).maybePop();
    Widget withClose(Widget body) => Stack(children: [
      Positioned.fill(child: body),
      Positioned(top: MediaQuery.paddingOf(context).top + dp(20), right: dp(16), child: _CloseButton(onTap: close)),
    ]);
    return Scaffold(
      backgroundColor: SereneColors.ground,
      body: DecoratedBox(
        decoration: _recapBack,
        child: asyncBody<YearInMusic>(
          data,
          (d) => d.plays == 0
              ? withClose(Padding(padding: EdgeInsets.all(dp(60)), child: EmptyState(title: 'No recap yet', message: allTime ? 'Nothing played yet.' : 'Nothing was played in the last 12 months.')))
              : _Story(data: d, guessFirst: guessFirst),
          loading: withClose(const SizedBox.shrink()),
          onRetry: () => ref.invalidate(yearInMusicProvider(allTime)),
        ),
      ),
    );
  }
}

/// The PC keeps glows off its pages.
BoxDecoration get _recapBack => isDesktop ? BoxDecoration(color: SereneColors.ground) : BoxDecoration(gradient: _recapGradient);

RadialGradient get _recapGradient => RadialGradient(
  center: const Alignment(0, -0.64),
  radius: 1.541,
  colors: [Skin.or(SereneColors.recapWine, (s) => s.wash), Skin.or(SereneColors.recapPlum, (s) => s.panel), SereneColors.ground],
  stops: const [0, 0.38, 0.75],
);

class _CloseButton extends StatelessWidget {
  const _CloseButton({required this.onTap});
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final s = SereneFit.realDp(context, SereneSizes.iconButtonVisible);
    return PressableSurface(
      key: const Key('recapClose'),
      onTap: onTap,
      circle: true,
      color: SereneColors.fill,
      width: s,
      height: s,
      touchMinWidth: SereneFit.realDp(context, SereneSizes.iconButton),
      touchMinHeight: SereneFit.realDp(context, SereneSizes.iconButton),
      alignment: Alignment.center,
      semanticLabel: 'Close',
      button: true,
      child: SereneIcon(SereneIcons.close, size: SereneFit.realDp(context, SereneSizes.iconButtonGlyph), color: SereneColors.ink),
    );
  }
}

class _Story extends ConsumerStatefulWidget {
  const _Story({required this.data, required this.guessFirst});
  final YearInMusic data;
  final bool guessFirst;
  @override
  ConsumerState<_Story> createState() => _StoryState();
}

class _StoryState extends ConsumerState<_Story> with SingleTickerProviderStateMixin {
  final _shot = GlobalKey();
  late final AnimationController _progress = AnimationController(vsync: this, duration: storyCardTime, animationBehavior: AnimationBehavior.preserve)..addStatusListener(_onProgress);
  late final RecapAudio _audio = ref.read(recapAudioProvider);
  late final int _seed = DateTime.now().year;
  int _index = 0;
  bool _holding = false;
  bool _left = false;

  /// A press that became a hold must not count as a tap when the finger lifts.
  bool _swallowTap = false;
  Timer? _holdTimer;
  List<StoryCard> _cards = const [];

  void _fire(Future<void> Function() call) {
    try {
      unawaited(call().catchError((_) {}));
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _cards = _build(ref.read(devicesProvider).value ?? const []);
    _fire(_audio.enter);
    _fire(() => _audio.playClip(_cards.first.track));
    _progress.forward();
  }

  List<StoryCard> _build(List<api.Device> devices) => buildStoryCards(widget.data, devices: devices, guessFirst: widget.guessFirst, seed: _seed);

  @override
  void dispose() {
    _holdTimer?.cancel();
    _progress.dispose();
    _leave();
    super.dispose();
  }

  void _leave() {
    if (_left) return;
    _left = true;
    _fire(_audio.leave);
  }

  void _onProgress(AnimationStatus s) {
    if (s == AnimationStatus.completed && _index < _cards.length - 1) _go(_index + 1);
  }

  void _go(int to) {
    final i = to.clamp(0, _cards.length - 1);
    if (i == _index) {
      _progress.forward(from: 0); // the first card going back, the last going on: start it again
      if (_holding) _progress.stop();
      return;
    }
    setState(() => _index = i);
    _fire(() => _audio.playClip(_cards[i].track));
    _progress.forward(from: 0);
    if (_holding) _progress.stop();
  }

  void _next() {
    if (_index >= _cards.length - 1) return; // stays on the last card
    _go(_index + 1);
  }

  void _down() {
    _swallowTap = false;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 250), () {
      _holding = true;
      _swallowTap = true;
      _progress.stop();
      _fire(_audio.hold);
    });
  }

  void _up() {
    _holdTimer?.cancel();
    if (!_holding) return;
    _holding = false;
    _progress.forward();
    _fire(_audio.release);
  }

  void _tap(double dx, double width) {
    if (_swallowTap) {
      _swallowTap = false;
      return;
    }
    if (dx < width / 3) {
      _go(_index - 1);
    } else {
      _next();
    }
  }

  void _close() {
    _leave();
    Navigator.of(context).maybePop();
  }

  Future<void> _share() async {
    final card = _cards[_index];
    try {
      final boundary = _shot.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      final dir = await getTemporaryDirectory();
      final file = File('${dir.path}/serene-year-in-music-${card.id}.png')..writeAsBytesSync(bytes.buffer.asUint8List());
      await SharePlus.instance.share(ShareParams(files: [XFile(file.path)], text: 'My year in music'));
    } catch (e) {
      if (mounted) showSereneMessage(context, plainError(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    _cards = _build(ref.watch(devicesProvider).value ?? const []);
    if (_index >= _cards.length) _index = _cards.length - 1;
    final card = _cards[_index];
    final pad = MediaQuery.paddingOf(context);
    final top = pad.top + dp(20);
    return Stack(children: [
      Positioned.fill(
        child: LayoutBuilder(
          builder: (context, c) => Listener(
            onPointerDown: (_) => _down(),
            onPointerUp: (_) => _up(),
            onPointerCancel: (_) => _up(),
            child: GestureDetector(
              key: const Key('recapTap'),
              behavior: HitTestBehavior.opaque,
              onTapUp: (d) => _tap(d.localPosition.dx, c.maxWidth),
              // What gets shared: the card with its own background, no buttons or progress.
              child: RepaintBoundary(
                key: _shot,
                child: DecoratedBox(
                  decoration: _recapBack,
                  child: Stack(children: [
                    Positioned.fill(
                      child: Padding(
                        padding: EdgeInsets.only(top: pad.top + dp(92), bottom: pad.bottom + dp(110)),
                        child: KeyedSubtree(key: ValueKey('card:${card.id}'), child: card.child),
                      ),
                    ),
                    if (card.brand)
                      Positioned(
                        top: top,
                        left: dp(16),
                        child: SizedBox(
                          height: SereneFit.atLeastReal(context, dp(96), SereneSizes.iconButton),
                          child: Row(children: [
                            SereneLogo(size: dp(80)),
                            SizedBox(width: dp(16)),
                            Text('Your year in music', style: SereneType.meta.copyWith(color: SereneColors.ink)),
                          ]),
                        ),
                      ),
                  ]),
                ),
              ),
            ),
          ),
        ),
      ),
      Positioned(
        top: pad.top + dp(6),
        left: dp(16),
        right: dp(16),
        child: IgnorePointer(child: _Bars(key: const Key('recapBars'), count: _cards.length, index: _index, progress: _progress)),
      ),
      Positioned(top: top, right: dp(16), child: _CloseButton(onTap: _close)),
      Positioned(
        left: 0,
        right: 0,
        bottom: pad.bottom + dp(24),
        child: Center(
          child: SerenePillButton(key: const Key('recapShare'), label: 'Share', icon: SereneIcons.share, kind: ButtonKind.secondary, onPressed: _share),
        ),
      ),
    ]);
  }
}

/// One thin round-capped bar per card: done ones full ink, the current one filling in amber.
class _Bars extends StatelessWidget {
  const _Bars({super.key, required this.count, required this.index, required this.progress});
  final int count, index;
  final Animation<double> progress;

  @override
  Widget build(BuildContext context) {
    final reduced = SereneMotion.reduced(context);
    Widget bar(Widget fill) => Expanded(
      child: SizedBox(
        height: dp(10),
        child: Stack(children: [
          Container(decoration: BoxDecoration(color: SereneColors.ghostLine, borderRadius: SereneRadii.pill)),
          Positioned.fill(child: fill),
        ]),
      ),
    );
    Widget solid(Color c) => DecoratedBox(decoration: BoxDecoration(color: c, borderRadius: SereneRadii.pill));
    return Row(children: [
      for (var i = 0; i < count; i++) ...[
        if (i > 0) SizedBox(width: dp(8)),
        bar(
          i < index
              ? solid(SereneColors.ink)
              : i > index
              ? const SizedBox.shrink()
              : reduced
              ? solid(SereneColors.amber)
              : AnimatedBuilder(
                  animation: progress,
                  builder: (context, _) => Align(
                    alignment: Alignment.centerLeft,
                    child: FractionallySizedBox(widthFactor: progress.value.clamp(0.0, 1.0), heightFactor: 1, child: solid(SereneColors.amber)),
                  ),
                ),
        ),
      ],
    ]);
  }
}
