import 'package:flutter/material.dart';
import 'theme/skin.dart';
import 'tokens.dart';

/// Dark Serene theme: Inter, no splash, pill-shaped controls. Amber is NOT the
/// Material primary colour (HANDOFF rule 3): stray Material parts come out ink; the
/// design widgets set amber themselves where the mockups use it (on, progress, playing).
ThemeData sereneTheme() {
  final light = Skin.now?.light ?? false;
  final scheme = light
      ? ColorScheme.light(
        primary: SereneColors.ink,
        onPrimary: SereneColors.ground,
        secondary: SereneColors.ink,
        onSecondary: SereneColors.ground,
        surface: SereneColors.surface,
        onSurface: SereneColors.ink,
        surfaceContainerHighest: SereneColors.surface2,
        error: SereneColors.bad,
        onError: SereneColors.ground,
        outline: SereneColors.line,
        )
      : ColorScheme.dark(
        primary: SereneColors.ink,
        onPrimary: SereneColors.ground,
        secondary: SereneColors.ink,
        onSecondary: SereneColors.ground,
        surface: SereneColors.surface,
        onSurface: SereneColors.ink,
        surfaceContainerHighest: SereneColors.surface2,
        error: SereneColors.bad,
        onError: SereneColors.ground,
        outline: SereneColors.line,
        );
  final text = TextTheme(
    displayLarge: SereneType.hero,
    headlineLarge: SereneType.title,
    headlineMedium: SereneType.section,
    titleLarge: SereneType.section,
    titleMedium: SereneType.rowStrong,
    bodyLarge: SereneType.row,
    bodyMedium: SereneType.row,
    bodySmall: SereneType.meta,
    labelLarge: SereneType.button,
    labelMedium: SereneType.chip,
    labelSmall: SereneType.caption,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: light ? Brightness.light : Brightness.dark,
    fontFamily: SereneType.family,
    colorScheme: scheme,
    scaffoldBackgroundColor: SereneColors.ground,
    canvasColor: SereneColors.ground,
    textTheme: text,
    splashFactory: NoSplash.splashFactory,
    highlightColor: SereneColors.transparent,
    textSelectionTheme: TextSelectionThemeData(cursorColor: SereneColors.on, selectionColor: SereneColors.amberFaint, selectionHandleColor: SereneColors.on),
    dividerColor: SereneColors.line,
    dividerTheme: DividerThemeData(color: SereneColors.line, thickness: 0.75, space: 0.75),
    iconTheme: IconThemeData(color: SereneColors.ink, size: SereneSizes.themeIcon / SereneSizes.testScale),
    primaryIconTheme: IconThemeData(color: SereneColors.ink, size: SereneSizes.themeIcon / SereneSizes.testScale),
    appBarTheme: const AppBarTheme(backgroundColor: SereneColors.transparent, elevation: 0, scrolledUnderElevation: 0),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: SereneColors.sheet,
      modalBarrierColor: SereneColors.scrim,
      shape: const RoundedRectangleBorder(borderRadius: SereneRadii.sheet),
      showDragHandle: false,
    ),
    sliderTheme: SliderThemeData(
      trackHeight: SereneSpace.sliderTrack,
      activeTrackColor: SereneColors.on,
      inactiveTrackColor: SereneColors.track,
      thumbColor: SereneColors.ink,
      overlayColor: SereneColors.transparent,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: SereneSpace.sliderKnob / 2, elevation: 0, pressedElevation: 0),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? SereneColors.ground : SereneColors.ink),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? SereneColors.on : SereneColors.track),
      trackOutlineColor: const WidgetStatePropertyAll(SereneColors.transparent),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: SereneColors.on),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: SereneColors.menuPill,
      elevation: 0,
      contentTextStyle: SereneType.row.px(30).copyWith(color: SereneColors.ink),
      // A long message must not turn the pill into a giant circle (fix #13): the
      // group radius is a pill for one line and stays a calm shape for more.
      // Prefer showSereneMessage, which also caps it at two plain lines.
      shape: const RoundedRectangleBorder(borderRadius: SereneRadii.group),
      behavior: SnackBarBehavior.floating,
      insetPadding: EdgeInsets.fromLTRB(dp(40), 0, dp(40), dp(30)),
    ),
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
    }),
  );
}
