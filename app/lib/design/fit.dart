import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../core/desktop/desktop_window.dart' show DesktopWindow;
import 'desktop/pc_theme.dart';
import 'tokens.dart';

/// Fits the whole app to the phone's real width: the mockups are 1080 px wide and
/// every size in this design system is mockup px / 2.7 (see [dp]), i.e. laid out
/// for a 400 dp wide screen. [SereneFit] lays the app out at exactly 400 dp wide and
/// scales it to the real width, so 1080 mockup px always equals the full screen
/// width (a 360 dp phone shows everything at 0.9x, a 412 dp phone at 1.03x) and
/// nothing overflows or floats. Text stays sharp because the scale is applied when
/// painting, not to a bitmap; taps, sheets, dialogs and the keyboard inset all go
/// through the same scale.
///
/// A wide window (an emulator or tablet lying down, where Android may ignore the
/// portrait lock) shows the app as an upright phone in the middle instead of
/// blowing it up to the full width.
///
/// Put it round the navigator once:
/// `MaterialApp(builder: (context, child) => SereneFit(child: child!), ...)`.
class SereneFit extends StatelessWidget {
  const SereneFit({super.key, required this.child, this.designWidth = SereneFit.mockupWidth}) : desktop = false;

  /// The PC app: the window keeps its own shape, and everything is drawn at [desktopScale]
  /// (a phone's sizes are too big for a mouse). Sizes in layout units read as normal.
  const SereneFit.desktop({super.key, required this.child}) : designWidth = SereneFit.mockupWidth, desktop = true;

  /// 14 px song rows on a PC, against 16 to 18 on a phone.
  static const desktopScale = 0.8;

  /// How tall the PC app's player along the bottom is (layout units); 0 on a phone.
  /// Messages stay above it.
  static double playerBar = 0;

  /// 1080 mockup px / 2.7.
  static const mockupWidth = 400.0;

  final Widget child;
  final double designWidth;
  final bool desktop;

  /// The current scale (real width / [mockupWidth]); 1 when there is no [SereneFit].
  static double scaleOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_FitScale>()?.scale ?? 1;

  /// Smallest height (layout dp) a tappable row may have so it is at least 48 real
  /// dp on this phone (fix #18): 48 / scale, e.g. 53.3 (144 mockup px) on a 360 dp
  /// phone, 48 (130 px) at the mockup's own 400 dp.
  static double minTapOf(BuildContext context) => 48 / scaleOf(context);

  /// Turns a size in REAL dp on the phone into layout units: realDp / scale. Use with
  /// the `SereneSizes` tokens, e.g. `SereneFit.realDp(context, SereneSizes.pillButton)`.
  static double realDp(BuildContext context, double v) => v / scaleOf(context);

  /// Layout units, but never smaller than [realMin] real dp (a floor for tap targets).
  static double atLeastReal(BuildContext context, double layout, double realMin) {
    final m = realDp(context, realMin);
    return layout > m ? layout : m;
  }

  /// Wide windows start here (dp); a split screen on a phone is narrower.
  static const _wideFrom = 600.0;

  /// The width the app takes in a window of [size].
  static double appWidth(Size size) {
    if (size.width < _wideFrom || size.width <= size.height * 0.75) return size.width;
    return (size.height * 0.5).clamp(320.0, size.width);
  }

  /// How much bigger or smaller than normal the PC app is drawn, as set in Settings. In a
  /// small window it only grows as far as everything still has its place.
  static double zoomIn(Size window) {
    final by = PcLook.size.value.by;
    return by <= 1 ? by : math.min(by, math.max(1, math.min(window.width / 800, window.height / 560)));
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    if (desktop) {
      return ValueListenableBuilder(
        valueListenable: DesktopWindow.mini,
        // The small player's window is made to measure.
        builder: (_, mini, _) => _FitScale(scale: 1, child: _scaled(mq, desktopScale * (mini ? 1 : zoomIn(mq.size)))),
      );
    }
    final wide = appWidth(mq.size);
    if (wide < mq.size.width) {
      return ColoredBox(
        color: SereneColors.ground,
        child: Center(
          child: SizedBox(
            width: wide,
            child: MediaQuery(
              data: mq.copyWith(
                size: Size(wide, mq.size.height),
                padding: mq.padding.copyWith(left: 0, right: 0),
                viewPadding: mq.viewPadding.copyWith(left: 0, right: 0),
              ),
              child: ClipRect(child: SereneFit(designWidth: designWidth, child: child)),
            ),
          ),
        ),
      );
    }
    final width = mq.size.width;
    if (width <= 0 || (width - designWidth).abs() < 0.01) return _FitScale(scale: 1, child: child);
    final s = width / designWidth;
    return _FitScale(scale: s, child: _scaled(mq, s));
  }

  Widget _scaled(MediaQueryData mq, double s) {
    EdgeInsets d(EdgeInsets e) => e / s;
    final scaled = mq.copyWith(
      size: mq.size / s,
      devicePixelRatio: mq.devicePixelRatio * s,
      padding: d(mq.padding),
      viewPadding: d(mq.viewPadding),
      viewInsets: d(mq.viewInsets),
      systemGestureInsets: d(mq.systemGestureInsets),
    );
    return MediaQuery(
      data: scaled,
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(width: mq.size.width / s, height: mq.size.height / s, child: child),
      ),
    );
  }
}

class _FitScale extends InheritedWidget {
  const _FitScale({required this.scale, required super.child});
  final double scale;
  @override
  bool updateShouldNotify(_FitScale old) => old.scale != scale;
}

/// [height] of a row that holds text: taller when the phone's text is set bigger.
double fitText(BuildContext context, double height) => height * math.max(1, MediaQuery.textScalerOf(context).scale(100) / 100);
