import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';

import 'icons.dart';
import 'now_playing.dart' show plainPlaybackError;
import 'parts.dart';
import 'playing_backend.dart';

/// Text style from a mockup size: [px] is the CSS font-size, [track] the
/// letter-spacing in em.
TextStyle pxText(double px, {FontWeight w = FontWeight.w400, double track = 0, double height = 1.25, Color? color}) =>
    TextStyle(fontFamily: SereneType.family, fontSize: dp(px), fontWeight: w, height: height, letterSpacing: dp(px) * track, color: color ?? SereneColors.ink);

/// A pill button with mockup numbers (`.pill-btn`): [height], [hPad] and
/// [fontPx] in mockup px. [kind] picks the look.
class PxPill extends StatelessWidget {
  const PxPill({super.key, required this.label, this.icon, this.iconPx = 44, this.height = 110, this.hPad = 44, this.fontPx = 34, this.kind = ButtonKind.secondary, this.onTap, this.expand = false});
  final String label;
  final Object? icon;
  final double iconPx, height, hPad, fontPx;
  final ButtonKind kind;
  final VoidCallback? onTap;
  final bool expand;

  @override
  Widget build(BuildContext context) => SerenePillButton(
        label: label,
        icon: icon,
        kind: kind,
        expand: expand,
        iconSize: dp(iconPx),
        // At least a small pill (48 dp touch target).
        height: math.max(dp(height), SereneFit.realDp(context, SereneSizes.pillButtonSmall)),
        sidePadding: dp(hPad),
        onPressed: onTap,
      );
}

/// The body of a pop-up. Sheets open as centred dialogs now, and the dialog
/// draws the card (colour, rounded corners), so this adds no container, top
/// curve or grab handle of its own, only the 60 px sides. With [height] it is
/// fixed (Queue) and the body scrolls; otherwise it hugs its content.
class PxSheet extends StatelessWidget {
  const PxSheet({super.key, this.title, this.subtitle, this.trailing, required this.child, this.scrollable = false, this.height});
  final String? title, subtitle;
  final Widget? trailing;
  final Widget child;
  final bool scrollable;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final fixed = height != null;
    Widget body = child;
    if (scrollable || fixed) {
      body = SingleChildScrollView(padding: EdgeInsets.only(bottom: fixed ? dp(80) : 0), child: child);
      body = fixed ? Expanded(child: body) : Flexible(child: body);
    }
    return Container(
      height: height,
      padding: EdgeInsets.fromLTRB(dp(60), dp(50), dp(60), fixed ? 0 : dp(60)),
      child: Column(mainAxisSize: fixed ? MainAxisSize.max : MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (title != null)
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Expanded(child: Text(title!, style: pxText(64, w: FontWeight.w700, track: -0.02, height: 1.1))),
            if (trailing != null) ...[SizedBox(width: dp(20)), trailing!],
          ]),
        if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(12)), child: Text(subtitle!, style: SereneType.meta)),
        body,
      ]),
    );
  }
}

/// Car mode: huge controls, high contrast, no small text, its own Exit pill.
class CarModePage extends ConsumerWidget {
  const CarModePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = snapshotOf(ref);
    final t = s.track;
    final backend = ref.read(playingBackendProvider);
    Future<void> run(Future<void> Function() f) async {
      try {
        await f();
      } catch (e) {
        if (context.mounted) showSereneMessage(context, e is NothingToPlay ? e.why : "Couldn't play that.");
      }
    }
    return SereneScaffold(
      tint: tintFor(t),
      calm: true,
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(dp(60), dp(30), dp(60), dp(40)),
        child: Column(children: [
          Row(children: [
            PIcon(PIcons.car, size: dp(52)),
            SizedBox(width: dp(16)),
            Expanded(child: Text('Car mode', style: SereneType.section)),
            PxPill(label: 'Exit', icon: PIcons.close, iconPx: 40, kind: ButtonKind.outline, onTap: () => Navigator.of(context).maybePop()),
          ]),
          SizedBox(height: dp(40)),
          RingCover(
            snapshot: s,
            size: dp(660),
            stroke: dp(12),
            coverFraction: 580 / 660,
            radiusFraction: 320 / 660,
            shadow: [BoxShadow(color: SereneColors.shadow40, offset: Offset(0, dp(30)), blurRadius: dp(60))],
          ),
          SizedBox(height: dp(44)),
          SereneMarquee(t?.title ?? 'Nothing playing', active: s.playing || s.buffering, textAlign: TextAlign.center, style: pxText(110, w: FontWeight.w900, track: -0.03, height: 1.02)),
          SizedBox(height: dp(14)),
          SereneMarquee(t?.artistDisplay ?? '', active: s.playing || s.buffering, textAlign: TextAlign.center, style: pxText(46, height: 1.2, color: SereneColors.ink2)),
          WaitingForNetwork(
            builder: (context, waiting) {
              final msg = waiting ? waitingForNetworkText : (s.lastError != null ? plainPlaybackError(s.lastError!) : null);
              if (msg == null) return const SizedBox.shrink();
              return Padding(
                padding: EdgeInsets.only(top: dp(20)),
                child: Text(msg, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: SereneType.meta),
              );
            },
          ),
          SizedBox(height: dp(60)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _CarButton(label: 'Previous', size: 230, icon: PIcons.previous, iconPx: 96, onTap: () => run(backend.previous)),
            SizedBox(width: dp(60)),
            _CarButton(label: s.playing ? 'Pause' : 'Play', size: 300, icon: s.playing ? PIcons.pause : PIcons.play, iconPx: 130, solid: true, onTap: () => run(backend.playPause)),
            SizedBox(width: dp(60)),
            _CarButton(label: 'Next', size: 230, icon: PIcons.next, iconPx: 96, onTap: () => run(backend.next)),
          ]),
          SizedBox(height: dp(80)),
          Row(children: [
            Expanded(child: _CarPill(label: 'Recent', icon: PIcons.clock, onTap: () => run(backend.playRecent))),
            SizedBox(width: dp(24)),
            Expanded(child: _CarPill(label: 'Liked', icon: PIcons.heartFilled, iconColor: SereneColors.on, onTap: () => run(backend.playLiked))),
            SizedBox(width: dp(24)),
            Expanded(child: _CarPill(label: 'Daily mix', icon: PIcons.dailyMix, onTap: () => run(backend.playDailyMix))),
          ]),
        ]),
      ),
    );
  }
}

class _CarButton extends StatelessWidget {
  const _CarButton({required this.label, required this.size, required this.icon, required this.iconPx, required this.onTap, this.solid = false});
  final String label;
  final Object icon;
  final double size, iconPx;
  final bool solid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: PressableSurface(
          circle: true,
          width: dp(size),
          height: dp(size),
          alignment: Alignment.center,
          color: solid ? SereneColors.ink : SereneColors.line,
          pressed: solid ? SereneColors.inkPressed : SereneColors.fillStrong,
          onTap: onTap,
          child: PIcon(icon, size: dp(iconPx), color: solid ? SereneColors.ground : SereneColors.ink),
        ),
      );
}

class _CarPill extends StatelessWidget {
  const _CarPill({required this.label, required this.icon, required this.onTap, this._iconColor});
  final String label;
  final Object icon;
  final Color? _iconColor;
  Color get iconColor => _iconColor ?? SereneColors.ink;
  final VoidCallback onTap;

  /// A pill (one regular pill high) in a third of the row: the icon sits above the label so the
  /// label gets the whole width and is one line that shrinks to fit.
  @override
  Widget build(BuildContext context) => PressableSurface(
        onTap: onTap,
        button: true,
        semanticLabel: label,
        color: SereneColors.surface,
        pressed: SereneColors.surface2,
        height: SereneFit.realDp(context, SereneSizes.pillButton),
        padding: EdgeInsets.symmetric(horizontal: SereneFit.realDp(context, 6)),
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          PIcon(icon, size: dp(48), color: iconColor),
          SizedBox(height: dp(8)),
          SereneFitLabel(label, style: pxText(40, w: FontWeight.w700, height: 1.0)),
        ]),
      );
}
