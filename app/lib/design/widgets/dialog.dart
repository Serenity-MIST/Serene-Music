import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../../core/desktop/desktop.dart';
import '../desktop/pc_kit.dart';
import '../fit.dart';
import '../icons.dart';
import '../tokens.dart';
import 'buttons.dart';

/// Corner radius of the centred pop-up card (the same big curve the old sheet had, all round).
const _cardRadius = BorderRadius.all(Radius.circular(80 / 2.7));

/// Motion (user rules #101): open = fade + scale 0.90 -> 1 over 200 ms ease-out; close = 150 ms fade only.
const Duration kDialogOpenDuration = Duration(milliseconds: 200);
const Duration kDialogCloseDuration = Duration(milliseconds: 150);
const double kDialogStartScale = 0.90;
const Curve kDialogOpenCurve = Curves.easeOutExpo;
const double kDialogBarrierOpacity = 0.5;
const double kDialogBlurSigma = 12;

/// Pop-up sizes in REAL dp (what the finger feels), turned into layout dp with the fit scale.
const double kDialogMaxWidth = 520;
const double kDialogButtonHeight = 48;
const double kDialogRowHeight = 60;

/// Seen by everything inside a [showSereneDialog] pop-up.
class SereneDialogScope extends InheritedWidget {
  const SereneDialogScope({super.key, required this.dismissible, required this.close, required super.child});
  final bool dismissible;

  /// Closes the pop-up (same as the back button).
  final VoidCallback close;

  /// The scope when inside a pop-up, otherwise null (e.g. a bottom sheet or a plain page).
  static SereneDialogScope? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SereneDialogScope>();

  /// A comfortable list row height for pop-ups (60 real dp) in layout dp.
  static double rowHeightOf(BuildContext context) => kDialogRowHeight / SereneFit.scaleOf(context);

  /// A big button height for pop-ups (48 real dp) in layout dp.
  static double buttonHeightOf(BuildContext context) => kDialogButtonHeight / SereneFit.scaleOf(context);

  @override
  bool updateShouldNotify(SereneDialogScope old) => old.dismissible != dismissible;
}

/// Shows [builder]'s content as a centred rounded card over a dimmed, blurred screen.
/// It scales 0.90 -> 1 and fades in over 200 ms, and fades out over 150 ms (see the kDialog constants), sits above
/// the keyboard, closes on the back button and, when [dismissible], on a tap outside the card.
Future<T?> showSereneDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
  bool useRootNavigator = true,
  String semanticLabel = 'Pop-up',
}) =>
    showGeneralDialog<T>(
      context: context,
      useRootNavigator: useRootNavigator,
      barrierDismissible: dismissible,
      barrierLabel: dismissible ? 'Close' : null,
      barrierColor: SereneColors.transparent,
      transitionDuration: isDesktop ? const Duration(milliseconds: 120) : kDialogOpenDuration,
      transitionBuilder: (context, animation, secondary, child) {
        if (isDesktop) {
          return FadeTransition(
            opacity: animation,
            child: Stack(fit: StackFit.expand, children: [const IgnorePointer(child: ColoredBox(color: Color(0x73000000))), child]),
          );
        }
        // The route runs one controller (open duration); the reverse curve finishes early so closing takes 150 ms.
        final closeEnd = 1 - kDialogCloseDuration.inMilliseconds / kDialogOpenDuration.inMilliseconds;
        final curved = CurvedAnimation(parent: animation, curve: kDialogOpenCurve, reverseCurve: Interval(closeEnd, 1));
        return Stack(fit: StackFit.expand, children: [
          IgnorePointer(
            child: AnimatedBuilder(
              animation: curved,
              builder: (context, _) => BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: kDialogBlurSigma * curved.value, sigmaY: kDialogBlurSigma * curved.value),
                child: ColoredBox(color: SereneColors.ground.withValues(alpha: kDialogBarrierOpacity * curved.value)),
              ),
            ),
          ),
          FadeTransition(
            opacity: curved,
            child: AnimatedBuilder(
              animation: animation,
              builder: (context, c) => Transform.scale(scale: animation.status == AnimationStatus.reverse ? 1 : kDialogStartScale + (1 - kDialogStartScale) * curved.value, child: c),
              child: child,
            ),
          ),
        ]);
      },
      pageBuilder: (context, _, _) => _DialogPage(dismissible: dismissible, semanticLabel: semanticLabel, builder: builder),
    );

class _DialogPage extends StatelessWidget {
  const _DialogPage({required this.dismissible, required this.semanticLabel, required this.builder});
  final bool dismissible;
  final String semanticLabel;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final scale = SereneFit.scaleOf(context);
    final inset = mq.viewInsets.bottom;
    final maxWidth = (mq.size.width - 2 * SereneSpace.gutter).clamp(0.0, isDesktop ? px(440) : kDialogMaxWidth / scale);
    final maxHeight = (mq.size.height - inset) * 0.82;
    void close() => Navigator.of(context).maybePop();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: dismissible ? close : null,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.only(bottom: inset),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight),
            // Taps on the card must not reach the dismiss layer.
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {},
              child: Semantics(
                scopesRoute: true,
                namesRoute: true,
                explicitChildNodes: true,
                label: semanticLabel,
                child: Material(
                  key: const Key('sereneDialogCard'),
                  color: isDesktop ? PcColors.flyout : SereneColors.sheet,
                  shape: isDesktop ? RoundedRectangleBorder(borderRadius: PcRadius.flyout, side: BorderSide(color: PcColors.edge, width: px(1))) : const RoundedRectangleBorder(borderRadius: _cardRadius),
                  clipBehavior: Clip.antiAlias,
                  child: SereneDialogScope(
                    dismissible: dismissible,
                    close: close,
                    // The card already sits above the keyboard: content must not add the inset again.
                    child: MediaQuery.removeViewInsets(
                      context: context,
                      removeBottom: true,
                      child: Builder(builder: builder),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// What a pop-up button looks like.
enum SereneDialogActionKind { primary, secondary }

/// One big full-width button in a [SereneDialogScaffold].
class SereneDialogAction {
  const SereneDialogAction(this.label, this.onPressed, {this.kind = SereneDialogActionKind.primary});
  final String label;
  final VoidCallback? onPressed;
  final SereneDialogActionKind kind;
}

/// The close (X) button, a 48 real dp target.
class SereneDialogClose extends StatelessWidget {
  const SereneDialogClose({super.key, this.onPressed});
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) {
    if (isDesktop) return PcIcon(SereneIcons.close, name: 'Close', onTap: onPressed ?? () => Navigator.of(context).maybePop());
    final tap = SereneFit.minTapOf(context);
    return Semantics(
      button: true,
      label: 'Close',
      excludeSemantics: true,
      // The tap lives here too: excluding the child below would otherwise drop it.
      onTap: onPressed ?? () => Navigator.of(context).maybePop(),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed ?? () => Navigator.of(context).maybePop(),
        child: SizedBox(width: tap, height: tap, child: Center(child: SereneIcon(SereneIcons.close, size: 22, color: SereneColors.ink2))),
      ),
    );
  }
}

/// Standard body of a pop-up: optional title and subtitle, [child], and stacked big buttons.
/// [scrollable] makes the content scroll inside the card (long lists).
class SereneDialogScaffold extends StatelessWidget {
  const SereneDialogScaffold({super.key, this.title, this.subtitle, this.child, this.actions = const [], this.scrollable = false, this.centered = true});
  final String? title;
  final String? subtitle;
  final Widget? child;
  final List<SereneDialogAction> actions;
  final bool scrollable;

  /// Centre the title and subtitle (default); false puts them on the left.
  final bool centered;

  /// Words on the left, and the buttons side by side on a darker band.
  Widget _pc(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Flexible(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(px(24)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null) Semantics(header: true, child: Text(title!, style: PcType.page.copyWith(fontSize: px(20)))),
              if (subtitle != null) Padding(padding: EdgeInsets.only(top: px(10)), child: Text(subtitle!, style: PcType.row.copyWith(height: 1.45))),
              if (child != null) ...[if (title != null || subtitle != null) SizedBox(height: px(18)), child!],
            ],
          ),
        ),
      ),
      if (actions.isNotEmpty)
        Container(
          padding: EdgeInsets.all(px(24)),
          color: const Color(0x29000000),
          child: Row(
            children: [
              for (final (i, a) in actions.indexed) ...[
                if (i > 0) SizedBox(width: px(8)),
                Expanded(child: PcButton(a.label, onTap: a.onPressed, strong: a.kind == SereneDialogActionKind.primary, wide: true)),
              ],
              // One button does not stretch across the whole window.
              if (actions.length == 1) ...[SizedBox(width: px(8)), const Spacer()],
            ],
          ),
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final scope = SereneDialogScope.maybeOf(context);
    if (isDesktop) return _pc(context);
    final buttonH = SereneDialogScope.buttonHeightOf(context);
    final align = centered ? TextAlign.center : TextAlign.start;
    final content = <Widget>[
      ?child,
    ];
    final body = scrollable
        ? Flexible(child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: content)))
        : Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: content);
    final showClose = scope?.dismissible ?? false;
    return Padding(
      padding: EdgeInsets.fromLTRB(dp(48), dp(showClose ? 20 : 48), dp(48), dp(48)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (showClose) Align(alignment: Alignment.centerRight, child: Transform.translate(offset: Offset(dp(24), 0), child: SereneDialogClose(onPressed: scope?.close))),
        if (title != null) Semantics(header: true, child: Text(title!, textAlign: align, style: SereneType.title.px(56))),
        if (subtitle != null) Padding(padding: EdgeInsets.only(top: dp(14)), child: Text(subtitle!, textAlign: align, style: SereneType.meta)),
        if (title != null || subtitle != null) SizedBox(height: dp(36)),
        if (child != null) body,
        for (var i = 0; i < actions.length; i++) ...[
          SizedBox(height: i == 0 && child != null ? dp(40) : dp(20)),
          switch (actions[i].kind) {
            SereneDialogActionKind.primary => PrimaryButton(label: actions[i].label, onPressed: actions[i].onPressed, expand: true, height: buttonH),
            SereneDialogActionKind.secondary => SecondaryButton(label: actions[i].label, onPressed: actions[i].onPressed, expand: true, outlined: true, height: buttonH),
          },
        ],
      ]),
    );
  }
}
