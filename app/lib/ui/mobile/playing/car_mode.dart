import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:serene_music/design/design.dart';

import 'icons.dart';
import 'parts.dart';
import 'playing_backend.dart';

/// Text style from a mockup size: [px] is the CSS font-size, [track] the
/// letter-spacing in em.
TextStyle pxText(double px, {FontWeight w = FontWeight.w400, double track = 0, double height = 1.25, Color color = SereneColors.ink}) =>
    TextStyle(fontFamily: SereneType.family, fontSize: dp(px), fontWeight: w, height: height, letterSpacing: dp(px) * track, color: color);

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
  Widget build(BuildContext context) {
    final (bg, pressed, fg, border) = switch (kind) {
      ButtonKind.primary => (SereneColors.ink, SereneColors.inkPressed, SereneColors.ground, null),
      ButtonKind.secondary => (SereneColors.surface, SereneColors.surface2, SereneColors.ink, null),
      ButtonKind.outline => (Colors.transparent, SereneColors.fill, SereneColors.ink, SereneColors.outline),
      ButtonKind.amber => (SereneColors.amber, SereneColors.amberPressed, SereneColors.ground, null),
    };
    return Semantics(
      button: true,
      label: label,
      child: PressableSurface(
        onTap: onTap,
        color: bg,
        pressed: pressed,
        borderColor: border,
        height: dp(height),
        padding: EdgeInsets.symmetric(horizontal: dp(hPad) - (border == null ? 0 : 3 / 2.7)),
        child: Row(mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
          if (icon != null) ...[PIcon(icon!, size: dp(iconPx), color: fg), SizedBox(width: dp(16))],
          Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pxText(fontPx, w: FontWeight.w700, height: 1.0, color: fg))),
        ]),
      ),
    );
  }
}

/// The bottom sheet of the mockups (`.sheet`): #14171c, 80 px top curve,
/// 120 x 12 grab, 60 px sides. With [height] it is fixed (Queue) and the body
/// scrolls; otherwise it hugs its content.
class PxSheet extends StatelessWidget {
  const PxSheet({super.key, this.title, this.subtitle, this.trailing, required this.child, this.scrollable = false, this.height});
  final String? title, subtitle;
  final Widget? trailing;
  final Widget child;
  final bool scrollable;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    final fixed = height != null;
    Widget body = child;
    if (scrollable || fixed) {
      body = SingleChildScrollView(padding: EdgeInsets.only(bottom: fixed ? dp(80) : 0), child: child);
      body = fixed ? Expanded(child: body) : Flexible(child: body);
    }
    return Container(
      height: height,
      padding: EdgeInsets.fromLTRB(dp(60), dp(30), dp(60), (fixed ? 0 : dp(80)) + bottom),
      decoration: const BoxDecoration(color: SereneColors.sheet, borderRadius: SereneRadii.sheet),
      child: Column(mainAxisSize: fixed ? MainAxisSize.max : MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Center(child: Container(width: dp(120), height: dp(12), decoration: BoxDecoration(color: SereneColors.grabHandle, borderRadius: BorderRadius.circular(dp(6))))),
        SizedBox(height: dp(40)),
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
    void run(Future<void> Function() f) => f().catchError((_) {});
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
          Text(t?.title ?? 'Nothing playing', textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: pxText(110, w: FontWeight.w900, track: -0.03, height: 1.02)),
          SizedBox(height: dp(14)),
          Text(t?.artistDisplay ?? '', textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: pxText(46, height: 1.2, color: SereneColors.ink2)),
          if (s.lastError != null) ...[
            SizedBox(height: dp(20)),
            Text(s.lastError!, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: SereneType.meta),
          ],
          SizedBox(height: dp(60)),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _CarButton(label: 'Previous', size: 230, icon: PIcons.previous, iconPx: 96, onTap: backend.previous),
            SizedBox(width: dp(60)),
            _CarButton(label: s.playing ? 'Pause' : 'Play', size: 300, icon: s.playing ? PIcons.pause : PIcons.play, iconPx: 130, solid: true, onTap: backend.playPause),
            SizedBox(width: dp(60)),
            _CarButton(label: 'Next', size: 230, icon: PIcons.next, iconPx: 96, onTap: backend.next),
          ]),
          SizedBox(height: dp(80)),
          Row(children: [
            Expanded(child: _CarPill(label: 'Recent', icon: PIcons.clock, onTap: () => run(backend.playRecent))),
            SizedBox(width: dp(24)),
            Expanded(child: _CarPill(label: 'Liked', icon: PIcons.heartFilled, iconColor: SereneColors.amber, onTap: () => run(backend.playLiked))),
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
  const _CarPill({required this.label, required this.icon, required this.onTap, this.iconColor = SereneColors.ink});
  final String label;
  final Object icon;
  final Color iconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        child: PressableSurface(
          height: dp(150),
          color: SereneColors.surface,
          alignment: Alignment.center,
          onTap: onTap,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            PIcon(icon, size: dp(48), color: iconColor),
            SizedBox(width: dp(18)),
            Flexible(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: pxText(40, w: FontWeight.w700, height: 1.0))),
          ]),
        ),
      );
}
