import 'package:flutter/material.dart';
import '../../core/desktop/device_word.dart';
import '../fit.dart';
import '../glyph.dart';
import '../icons.dart';
import '../logo.dart';
import '../tokens.dart';
import 'buttons.dart';

/// Calm offline signal (`.offline`): 40 dp pill, cloud-off icon and a line. Home, Search (offline).
/// Not an error: there is no offline screen or switch.
class OfflinePill extends StatelessWidget {
  const OfflinePill({super.key, this.label = "Offline · showing what's on this $deviceWord"});
  final String label;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: Container(
          constraints: BoxConstraints(minHeight: SereneFit.realDp(context, SereneSizes.pillButtonSmall)),
          padding: EdgeInsets.fromLTRB(SereneFit.realDp(context, 14), 0, SereneFit.realDp(context, 18), 0),
          decoration: const BoxDecoration(color: SereneColors.fill, borderRadius: SereneRadii.pill),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            SereneIcon(SereneIcons.cloudOff, size: SereneFit.realDp(context, 22), color: SereneColors.ink2),
            SizedBox(width: SereneFit.realDp(context, 10)),
            Flexible(child: SereneFitLabel(label, textAlign: TextAlign.start, style: SereneType.chip.copyWith(color: SereneColors.ink))),
          ]),
        ),
      );
}

/// One pill of the empty state: ink-filled or outlined, 56 dp high (round 2; [heightPx] and
/// [fontPx] are kept for old callers and ignored), [widthPx] wide.
class _StatePill extends StatelessWidget {
  const _StatePill({required this.label, required this.icon, required this.onTap, required this.widthPx, required this.heightPx, required this.fontPx, required this.primary});
  final String label;
  final Object? icon;
  final VoidCallback? onTap;
  final double widthPx;
  final double heightPx;
  final double fontPx;
  final bool primary;
  @override
  Widget build(BuildContext context) {
    final fg = primary ? SereneColors.ground : SereneColors.ink;
    return PressableSurface(
      onTap: onTap,
      button: true,
      announceWhenDisabled: true,
      color: primary ? SereneColors.ink : SereneColors.transparent,
      pressed: primary ? SereneColors.inkPressed : SereneColors.fill,
      borderColor: primary ? null : SereneColors.outline,
      width: dp(widthPx),
      minHeight: SereneFit.realDp(context, SereneSizes.pillButton),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (icon != null) ...[sereneGlyph(icon, size: SereneFit.realDp(context, SereneSizes.pillIcon), color: fg), SizedBox(width: SereneFit.realDp(context, 10))],
        Flexible(child: SereneFitLabel(label, style: SereneType.button.copyWith(color: fg))),
      ]),
    );
  }
}

/// Empty state: the logo, title, one line, an ink primary pill and an optional outline pill.
/// Library on first launch ("Nothing here yet").
///
/// Anchored near the top like the mockup: [topGap] (dp, default 200 px) sits above the art.
class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.title, required this.message, this.art, this.primaryLabel, this.primaryIcon, this.onPrimary, this.secondaryLabel, this.secondaryIcon, this.onSecondary, this.topGap});
  final String title;
  final String message;

  /// Defaults to the [SereneLogo], 280 px.
  final Widget? art;
  final String? primaryLabel;

  /// A [SereneIconData] (or an old Material [IconData]).
  final Object? primaryIcon;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final Object? secondaryIcon;
  final VoidCallback? onSecondary;

  /// Space above the art in dp. Default 200 px.
  final double? topGap;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter, topGap ?? dp(200), SereneSpace.gutter, 0),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ExcludeSemantics(child: art ?? SereneLogo(size: dp(280))),
            SizedBox(height: dp(60)),
            Text(title, textAlign: TextAlign.center, style: SereneType.title),
            SizedBox(height: dp(24)),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: dp(820)),
              child: Text(message, textAlign: TextAlign.center, style: SereneType.row.copyWith(color: SereneColors.ink2)),
            ),
            if (primaryLabel != null) ...[SizedBox(height: dp(70)), _StatePill(label: primaryLabel!, icon: primaryIcon, onTap: onPrimary, widthPx: 640, heightPx: 130, fontPx: 38, primary: true)],
            if (secondaryLabel != null) ...[SizedBox(height: dp(24)), _StatePill(label: secondaryLabel!, icon: secondaryIcon, onTap: onSecondary, widthPx: 640, heightPx: 110, fontPx: 34, primary: false)],
          ]),
        ),
      );
}

/// Error state: calm disc with a red dot, title, what failed, "Try again" pill.
/// No raw errors. Album page that can't load.
///
/// [subtitle] is the small line under the title (the album and artist), [message] the
/// plain explanation, [footer] the "songs still play" line. Anchored near the top:
/// [topGap] (dp, default 60 px).
class ErrorState extends StatelessWidget {
  const ErrorState({super.key, required this.title, required this.message, this.onRetry, this.retryLabel = 'Try again', this.footer, this.subtitle, this.topGap});
  final String title;
  final String message;
  final String? subtitle;
  final VoidCallback? onRetry;
  final String retryLabel;
  final Widget? footer;

  /// Space above the disc in dp. Default 60 px.
  final double? topGap;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(SereneSpace.gutter, topGap ?? dp(60), SereneSpace.gutter, 0),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(
              width: dp(260),
              height: dp(260),
              child: Stack(clipBehavior: Clip.none, children: [
                Container(
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.surface),
                  child: SereneIcon(SereneIcons.disc, size: dp(130), color: SereneColors.ink2),
                ),
                Positioned(
                  right: dp(30 - 8),
                  top: dp(30 - 8),
                  // 40 px red dot with an 8 px ring in the ground colour.
                  child: Container(
                    width: dp(56),
                    height: dp(56),
                    alignment: Alignment.center,
                    decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.ground),
                    child: Container(width: dp(40), height: dp(40), decoration: const BoxDecoration(shape: BoxShape.circle, color: SereneColors.bad)),
                  ),
                ),
              ]),
            ),
            SizedBox(height: dp(56)),
            Text(title, textAlign: TextAlign.center, style: SereneType.title),
            if (subtitle != null) ...[SizedBox(height: dp(14)), Text(subtitle!, textAlign: TextAlign.center, style: SereneType.meta)],
            SizedBox(height: dp(subtitle != null ? 28 : 14)),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: dp(900)),
              child: Text(message, textAlign: TextAlign.center, style: SereneType.row.copyWith(color: SereneColors.ink2)),
            ),
            if (onRetry != null) ...[SizedBox(height: dp(56)), _StatePill(label: retryLabel, icon: SereneIcons.refresh, onTap: onRetry, widthPx: 420, heightPx: 110, fontPx: 34, primary: true)],
            if (footer != null) ...[SizedBox(height: dp(48)), footer!],
          ]),
        ),
      );
}

/// Pulsing skeleton shape made only of circles and pills (`.sk`: ink at 8%). Loading state
/// of every list. [opacity] fades a block down the page (the mockup steps 1, .7, .45).
class SkeletonBlock extends StatefulWidget {
  const SkeletonBlock({super.key, this.width, this.height = 40 / 2.7, this.circle = false, this.animate = true, this.opacity = 1});
  final double? width;
  final double height;
  final bool circle;
  final bool animate;
  final double opacity;
  @override
  State<SkeletonBlock> createState() => _SkeletonBlockState();
}

class _SkeletonBlockState extends State<SkeletonBlock> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));
  @override
  void initState() {
    super.initState();
    if (widget.animate) _c.repeat(reverse: true);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
        child: AnimatedBuilder(
        animation: _c,
        builder: (_, _) => Container(
          width: widget.circle ? widget.height : widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            shape: widget.circle ? BoxShape.circle : BoxShape.rectangle,
            borderRadius: widget.circle ? null : SereneRadii.pill,
            // Rests at the mockup's 8%; the pulse breathes 6 to 10%.
            color: widget.animate
                ? SereneColors.ink.withValues(alpha: (0.06 + 0.04 * Curves.easeInOut.transform(_c.value)) * widget.opacity)
                : SereneColors.fill.withValues(alpha: SereneColors.fill.a * widget.opacity),
          ),
        ),
        ),
      );
}

/// Skeleton for a track list: circle plus two pill lines per row (`.row`, 120 px high).
/// [opacity] fades the row; [titleWidth] and [subtitleWidth] (dp) vary the lines per row.
class SkeletonRow extends StatelessWidget {
  const SkeletonRow({super.key, this.animate = true, this.opacity = 1, this.titleWidth, this.subtitleWidth});
  final bool animate;
  final double opacity;
  final double? titleWidth;
  final double? subtitleWidth;
  @override
  Widget build(BuildContext context) => SizedBox(
        height: SereneFit.realDp(context, SereneSizes.rowH),
        child: Row(children: [
          SkeletonBlock(circle: true, height: SereneFit.realDp(context, SereneSizes.rowCover), animate: animate, opacity: opacity),
          SizedBox(width: SereneFit.realDp(context, SereneSizes.rowGap)),
          Expanded(
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              SkeletonBlock(width: titleWidth ?? dp(440), height: SereneFit.realDp(context, 14), animate: animate, opacity: opacity),
              SizedBox(height: SereneFit.realDp(context, 8)),
              SkeletonBlock(width: subtitleWidth ?? dp(280), height: SereneFit.realDp(context, 11), animate: animate, opacity: opacity * 0.6),
            ]),
          ),
        ]),
      );
}

/// Whole-page loading skeleton (chips, three big circles, rows), fading down the page
/// with a quiet caption. The real title stays above it (the 36 px gap under the title is
/// built in); the mini player keeps working.
class LoadingSkeleton extends StatelessWidget {
  const LoadingSkeleton({super.key, this.caption = 'Asking your sources…', this.rows = 3, this.animate = true});
  final String? caption;
  final int rows;
  final bool animate;

  static const _rowTitle = [440.0, 380.0, 460.0];
  static const _rowSub = [280.0, 240.0, 300.0];

  @override
  Widget build(BuildContext context) {
    Widget bar(double w, double h, {double opacity = 1}) => SkeletonBlock(width: dp(w), height: dp(h), animate: animate, opacity: opacity);
    Widget tile(double fade, double labelW) => Column(children: [
          SkeletonBlock(circle: true, height: dp(260), animate: animate, opacity: fade),
          SizedBox(height: dp(22)),
          bar(labelW, 32, opacity: fade),
        ]);
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.symmetric(horizontal: SereneSpace.gutter),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(height: dp(36)),
        Row(children: [
          for (final (i, w) in const [200.0, 170.0, 230.0].indexed) ...[if (i > 0) SizedBox(width: SereneFit.realDp(context, SereneSizes.chipGap)), SkeletonBlock(width: dp(w), height: SereneFit.realDp(context, SereneSizes.chip), animate: animate)],
        ]),
        SizedBox(height: dp(56)),
        bar(380, 44),
        SizedBox(height: dp(30)),
        Row(children: [tile(1, 200), SizedBox(width: dp(36)), tile(0.7, 170), SizedBox(width: dp(36)), tile(0.45, 190)]),
        SizedBox(height: dp(60)),
        bar(300, 44),
        SizedBox(height: dp(20)),
        for (var i = 0; i < rows; i++)
          SkeletonRow(
            animate: animate,
            opacity: i == 0 ? 1 : i == 1 ? 0.75 : (0.5 - 0.1 * (i - 2)).clamp(0.2, 0.5),
            titleWidth: dp(_rowTitle[i % 3]),
            subtitleWidth: dp(_rowSub[i % 3]),
          ),
        if (caption != null) Padding(padding: EdgeInsets.only(top: dp(40)), child: Center(child: Text(caption!, style: SereneType.meta))),
      ]),
    );
  }
}
