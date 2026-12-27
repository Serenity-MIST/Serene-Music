// Serene design tokens. Names mirror design/mobile/tokens.css.
// Mockup values are measured at 1080 px wide; dp = px / 2.7 (see [dp]).
import 'package:flutter/material.dart';

import '../core/desktop/desktop.dart';
import 'desktop/pc_theme.dart';
import 'theme/skin.dart';

/// Converts a mockup pixel value (1080 px wide board) to logical pixels.
double dp(num px) => px / 2.7;

/// Colours. `--ink2` etc. are baked as alpha colours.
class SereneColors {
  SereneColors._();
  static Color get ground => Skin.or(const Color(0xFF0B0D10), (s) => s.bg);
  static Color get surface => Skin.or(const Color(0xFF15181D), (s) => s.card);
  static Color get surface2 => Skin.or(const Color(0xFF1D2128), (s) => s.card2);
  static Color get ink => Skin.inkAs(const Color(0xFFF4F1EA));
  static Color get ink2 => Skin.or(const Color(0x9EF4F1EA), (s) => s.ink2); // 62%
  static Color get ink3 => Skin.or(const Color(0x61F4F1EA), (s) => s.ink3); // 38%
  static Color get line => Skin.or(const Color(0x1AF4F1EA), (s) => s.line); // 10%
  static Color get amber => Skin.or(const Color(0xFFF2A541), (s) => s.on);

  /// Playing, chosen or switched on: amber on a phone, the chosen colour on a PC.
  static Color get on => isDesktop && Skin.now == null ? PcLook.on : amber;
  static Color get onSoft => on.withValues(alpha: 0.18);
  static Color get onPressed => isDesktop && Skin.now == null ? Color.lerp(PcLook.on, ground, 0.14)! : amberPressed;

  /// Written on [on].
  /// The strongest button and the chip that is on: ink on the app's own look, the
  /// theme's colour on a theme.
  static Color get strong => Skin.or(ink, (s) => s.on);
  static Color get onStrong => Skin.or(ground, (s) => s.onInk);

  /// A chip that is off. It may lie on a picture, so on a theme it is not see-through.
  static Color get chip => Skin.or(fill, (s) => s.card.withValues(alpha: 0.9));
  static Color get onInk => Skin.or(ground, (s) => s.onInk);
  static const bloom = Color(0xFFD71A20); // brand moments only
  static Color get ok => Skin.or(const Color(0xFF6FCF8E), (s) => s.light ? const Color(0xFF1E7A41) : const Color(0xFF6FCF8E));
  static Color get warn => Skin.or(const Color(0xFFF2C14E), (s) => s.light ? const Color(0xFF8A5A00) : const Color(0xFFF2C14E));
  static Color get bad => Skin.or(const Color(0xFFEF5B5B), (s) => s.light ? const Color(0xFFB3261E) : const Color(0xFFEF5B5B));

  /// Default cover tint (Low Tide). Real tint comes from the playing cover.
  static const tint = Color(0xFF0F4A55);

  // Values used inside the mockups beyond tokens.css.
  static Color get sheet => Skin.or(const Color(0xFF14171C), (s) => s.panel);
  static Color get field => Skin.or(const Color(0xFF1A1E24), (s) => s.card);
  static Color get menuPill => Skin.or(const Color(0xFF232830), (s) => s.card2);
  static Color get lifted => Skin.or(const Color(0xFF272C35), (s) => s.card2);
  static Color get miniPlayerDefault => Skin.or(const Color(0xFF123A42), (s) => s.bar);

  /// ink at 8%: round buttons, chips, skeleton fill.
  static Color get fill => Skin.inkAs(const Color(0x14F4F1EA));
  /// ink at 12%: active nav pill.
  static Color get fillStrong => Skin.inkAs(const Color(0x1FF4F1EA));
  /// ink at 16-18%: switch off track, slider track.
  static Color get track => Skin.inkAs(const Color(0x2AF4F1EA));
  /// ink at 80%: chip text.
  static Color get chipText => Skin.inkAs(const Color(0xCCF4F1EA));
  /// amber at 18%: downloaded mark fill.
  static Color get amberSoft => Skin.or(const Color(0x2EF2A541), (s) => s.on.withValues(alpha: 0.18));
  /// Modal scrim rgba(5,6,7,.6).
  static const scrim = Color(0x99050607);
  static Color get grabHandle => Skin.inkAs(const Color(0x40F4F1EA));
  static Color get outline => Skin.inkAs(const Color(0x4DF4F1EA)); // 30%

  /// ink at 10%: neutral tag fill.
  static Color get tagFill => Skin.inkAs(const Color(0x1AF4F1EA));
  /// ink at 25% / 40%: ghost and outline tag borders.
  static Color get ghostLine => Skin.inkAs(const Color(0x40F4F1EA));
  static Color get outlineStrong => Skin.inkAs(const Color(0x66F4F1EA));
  /// ink at 70%: capsule second line.
  static Color get ink70 => Skin.inkAs(const Color(0xB3F4F1EA));
  /// ink at 18%: mini player ring track.
  static Color get ringTrack => Skin.inkAs(const Color(0x2EF4F1EA));
  /// amber at 14%: the Downloaded songs disc.
  static Color get amberFaint => Skin.or(const Color(0x24F2A541), (s) => s.on.withValues(alpha: 0.14));
  /// Pressed fills for the ink and amber pills.
  static Color get inkPressed => Skin.or(const Color(0xFFDAD6CE), (s) => Color.lerp(s.ink, s.bg, 0.12)!);
  static Color get amberPressed => Skin.or(const Color(0xFFD98F32), (s) => Color.lerp(s.on, s.bg, 0.14)!);
  /// Black, for cover shadows only.
  static const shadow = Color(0xFF000000);
  static const transparent = Color(0x00000000);
  /// Low Tide capsule / listening capsule fill (board 05 `.cap`, board 01 Profile).
  static Color get tintCapsule => Skin.or(const Color(0xFF123F48), (s) => s.card2);
  /// Limit-slider cap past the used part (board 02, rgba(244,241,234,.34)).
  static Color get sliderCap => Skin.inkAs(const Color(0x57F4F1EA));

  // ---- Added 7 Dec (fix round 1): colours the screens had typed in. ----
  /// Ink at other strengths (Now Playing chips and controls, rings, bars).
  static Color get ink7 => Skin.inkAs(const Color(0x12F4F1EA));
  static Color get ink14 => Skin.inkAs(const Color(0x24F4F1EA));
  static Color get ink16 => Skin.inkAs(const Color(0x29F4F1EA));
  static Color get ink20 => Skin.inkAs(const Color(0x33F4F1EA));
  static Color get ink52 => Skin.inkAs(const Color(0x85F4F1EA));
  static Color get ink80 => Skin.inkAs(const Color(0xCCF4F1EA)); // same as chipText
  static const white = Color(0xFFFFFFFF);
  /// Slightly raised ground (sync page backdrop disc).
  static Color get groundRaised => Skin.or(const Color(0xFF101318), (s) => s.panel);
  /// Shadow strengths used by the mockups: cover lift 40%, artist header 45%,
  /// big artist cover 50%, dragged row 55%; Calm lyric text glow.
  /// Softer on a light theme, and in its own colour.
  static Color _shadow(Color own) => Skin.or(own, (s) => s.light ? s.ink.withValues(alpha: own.a * 0.42) : own);
  static Color get shadow40 => _shadow(const Color(0x66000000));
  static Color get shadow45 => _shadow(const Color(0x73000000));
  static Color get shadow50 => _shadow(const Color(0x80000000));
  static Color get shadow55 => _shadow(const Color(0x8C000000));
  static const calmTextShadow = Color(0x59041E24);
  /// Capsule fills per cover (board 05 `.cap`): Low Tide is [tintCapsule].
  static const capsuleLantern = Color(0xFF45182A);
  static const capsuleNorth = Color(0xFF1C2848);
  static const capsuleBloom = Color(0xFF18361F);
  static const capsuleEmber = Color(0xFF4A2A1C);
  /// Artist page tint (board 03 Artist).
  static Color get artistTint => Skin.or(const Color(0xFF1F7A88), (s) => s.wash);
  /// Now Playing / Calm, Low Tide look: background stops and the calm blobs.
  static Color get npTop => Skin.or(const Color(0xFF145561), (s) => s.wash);
  static Color get npMid => Skin.or(const Color(0xFF0D3139), (s) => s.panel);
  static Color get calmBase => Skin.or(const Color(0xFF0A3540), (s) => s.bg);
  static Color get calmBlob1 => Skin.or(const Color(0xFF1A8A96), (s) => s.on);
  static Color get calmBlob2 => Skin.or(const Color(0xFF0E6B78), (s) => s.wash);
  static Color get calmBlob3 => Skin.or(const Color(0xFF08323B), (s) => s.panel);
  static Color get amberLight => Skin.or(const Color(0xFFF6C27A), (s) => s.hot);
  /// Recap 2026 wine fade (board 03 Recap) and the green sync glow (board 01 Sync).
  static const recapWine = Color(0xFF5B1220);
  static const recapPlum = Color(0xFF2A0A12);
  static Color get syncGlow => Skin.or(const Color(0xFF123524), (s) => s.wash);

  /// `--tint-bg`: full-screen tint fade (Calm mode / Now Playing). For the Low Tide
  /// tint it is exactly the mockup's #145561 -> #0d3139 (42%) -> ground (78%).
  static LinearGradient tintBg(Color tint) {
    final skin = Skin.now;
    if (skin != null) return LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [skin.wash, Color.lerp(skin.wash, skin.bg, 0.6)!, skin.bg], stops: const [0.0, 0.42, 0.78]);
    final top = tint == SereneColors.tint ? const Color(0xFF145561) : _scale(tint, 1.15);
    final mid = tint == SereneColors.tint ? const Color(0xFF0D3139) : Color.lerp(tint, ground, 0.41)!;
    return LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, mid, ground], stops: const [0.0, 0.42, 0.78]);
  }

  /// `--tint-top`: top-of-screen fade. For the Low Tide tint the top is exactly the
  /// mockup's #0f3a43, fading to transparent at 42% (same colour, alpha 0, as CSS does).
  static LinearGradient tintTop(Color tint) {
    final top = tintTopColor(tint);
    return LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, top.withValues(alpha: 0)], stops: const [0.0, 0.42]);
  }

  /// Top colour of [tintTop].
  static Color tintTopColor(Color tint) => Skin.now != null ? Skin.now!.wash : tint == SereneColors.tint ? const Color(0xFF0F3A43) : Color.lerp(tint, ground, 0.26)!;

  /// Mini player fill for a cover tint (Low Tide: the mockup's #123a42).
  static Color miniTint(Color tint) => Skin.now != null ? Skin.now!.bar : tint == SereneColors.tint ? miniPlayerDefault : Color.lerp(tint, ground, 0.27)!;

  static Color _scale(Color c, double k) =>
      Color.from(alpha: 1, red: (c.r * k).clamp(0.0, 1.0), green: (c.g * k).clamp(0.0, 1.0), blue: (c.b * k).clamp(0.0, 1.0));
}

/// Old two-colour stand-ins for the made-up covers, kept so screens build. A shared
/// widget given one of these draws the exact layered art ([SereneCover] in covers.dart)
/// instead. New code passes a [SereneCover].
class SereneCovers {
  SereneCovers._();
  static const lowTide = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF0E4552), Color(0xFF1A6470)]);
  static const lantern = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF6B2333), Color(0xFF2A0D17)]);
  static const north = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF22325A), Color(0xFF0F172C)]);
  static const bloom = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF4AA86A), Color(0xFF2F7A4B)]);
  static const dust = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFD0A77C), Color(0xFF7C4F33)]);
  static const liked = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFFF2A541), Color(0xFFB5562F)]);
  static const ember = LinearGradient(begin: Alignment.topRight, end: Alignment.bottomLeft, colors: [Color(0xFFE0603A), Color(0xFF5A1A12)]);
  static const mist = LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Color(0xFF8AA3B8), Color(0xFF2F3E4F)]);
  static const artist = LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Color(0xFF1A6470), Color(0xFF0D3139)]);
  static const all = [lowTide, lantern, north, bloom, dust, liked, ember, mist, artist];
}

/// Type scale (Inter 400/700/900). Sizes are px/2.7. Round 3 (9 Dec): raised in round 2, brought down a little so they sit in the smaller controls. On the 360 dp test phone (scale 0.9) the real sizes are: row 16, meta 13.3, chip 14.3, button 16, section 16.7, caption 12.3, nav label 11.7. tracking is em * size. A null
/// height is CSS "normal" (Inter: 1.21), used where the mockup sets no line height.
class SereneType {
  SereneType._();
  static const family = 'Inter';

  static TextStyle _s(double px, FontWeight w, double? height, double tracking, Color c) => TextStyle(
        fontFamily: family,
        fontSize: px / 2.7,
        fontWeight: w,
        height: height,
        // CSS puts half the extra line height above the text and half below.
        leadingDistribution: TextLeadingDistribution.even,
        letterSpacing: px / 2.7 * tracking,
        color: c,
      );

  static TextStyle get hero => Skin.heading(_s(96, FontWeight.w900, 1.02, -0.03, SereneColors.ink));
  static TextStyle get title => Skin.heading(_s(64, FontWeight.w700, 1.1, -0.02, SereneColors.ink));
  static TextStyle get section => Skin.heading(_s(50, FontWeight.w700, 1.2, -0.01, SereneColors.ink));
  static TextStyle get row => _s(48, FontWeight.w400, 1.25, 0, SereneColors.ink);
  static TextStyle get rowStrong => _s(48, FontWeight.w700, 1.25, 0, SereneColors.ink);
  static TextStyle get meta => _s(40, FontWeight.w400, 1.3, 0, SereneColors.ink2);
  static TextStyle get lyrics => _s(68, FontWeight.w700, 1.2, 0, SereneColors.ink);
  static TextStyle get wordmark => Skin.heading(_s(150, FontWeight.w900, 1.0, -0.04, SereneColors.ink));
  static TextStyle get chip => _s(43, FontWeight.w400, null, 0, SereneColors.chipText);
  static TextStyle get chipOn => _s(43, FontWeight.w700, null, 0, SereneColors.onStrong);
  static TextStyle get navLabel => _s(36, FontWeight.w400, null, 0, SereneColors.ink3);
  static TextStyle get tag => _s(36, FontWeight.w700, null, 0, SereneColors.ink);
  static TextStyle get button => _s(48, FontWeight.w700, null, 0, SereneColors.ink);
  static TextStyle get buttonSmall => _s(43, FontWeight.w700, null, 0, SereneColors.ink);
  static TextStyle get field => _s(46, FontWeight.w400, 1.2, 0, SereneColors.ink);
  static TextStyle get value => _s(46, FontWeight.w700, 1.2, 0, SereneColors.ink);
  static TextStyle get caption => _s(37, FontWeight.w400, 1.25, 0, SereneColors.ink2);
}

/// Spacing and sizes (from tokens.css and DESIGN.md "Shapes and sizes").
class SereneSpace {
  SereneSpace._();
  static const gutter = 60 / 2.7;
  static const gap = 24 / 2.7;
  static const pillH = SereneSizes.pillButton / SereneSizes.testScale;
  static const chipH = SereneSizes.chip / SereneSizes.testScale;
  static const roundBtn = SereneSizes.iconButton / SereneSizes.testScale;
  static const rowCover = SereneSizes.rowCover / SereneSizes.testScale;
  static const rowH = SereneSizes.rowH / SereneSizes.testScale;
  static const compactRowH = SereneSizes.rowHCompact / SereneSizes.testScale;
  static const nowPlayingCover = 760 / 2.7;
  /// Mockup status bar height, and a screen's top padding under it (.screen).
  static const statusBar = 80 / 2.7;
  static const screenTop = 30 / 2.7;
  /// Room the floating chrome takes at the bottom (.screen.with-chrome bottom: 220px).
  static const chromeBottom = 220 / 2.7;
  /// Gap under the nav (1920 - 1870).
  static const navBottom = 50 / 2.7;
  static const ringStroke = 10 / 2.7;
  static const capsuleW = 124.0;
  static const capsuleH = 184.0;
  static const capsuleCover = 104.0;
  static const miniPlayerH = SereneSizes.miniPlayer / SereneSizes.testScale;
  static const navH = SereneSizes.nav / SereneSizes.testScale;
  static const navItemH = (SereneSizes.nav - 12) / SereneSizes.testScale;
  static const floatSide = 40 / 2.7;
  static const switchW = SereneSizes.switchW / SereneSizes.testScale;
  static const switchH = SereneSizes.switchH / SereneSizes.testScale;
  static const switchKnob = SereneSizes.switchKnob / SereneSizes.testScale;
  static const segH = SereneSizes.segH / SereneSizes.testScale;
  static const sliderTrack = SereneSizes.sliderTrack / SereneSizes.testScale;
  static const sliderKnob = SereneSizes.sliderKnob / SereneSizes.testScale;
  static const sheetTopRadius = 80 / 2.7;
  static const grabW = 120 / 2.7;
  static const grabH = 12 / 2.7;
  static const downloadedMark = 17.0;
  static const circleTileW = 84.0;
  static const groupRadius = 60 / 2.7;
  static const searchH = SereneSizes.searchField / SereneSizes.testScale;
  static const tagH = SereneSizes.tag / SereneSizes.testScale;
}

/// Round 2 "big controls" sizes, in REAL dp on the phone (what a thumb and an eye
/// see), not layout units. The app is laid out 400 units wide and scaled to the phone
/// ([SereneFit]), so a widget turns a real size into layout units with
/// `SereneFit.realDp(context, SereneSizes.x)`. [SereneSpace] holds the same sizes
/// pre-divided by [testScale] (0.9, the 360 dp test phone), for places with no context.
/// Text sizes are in [SereneType], also calibrated to scale 0.9.
class SereneSizes {
  SereneSizes._();

  /// Scale on the 360 dp test phone (360 / 400).
  static const testScale = 0.9;

  // ---- Spacing: the 4 dp grid (batch-2 #159). ----
  static const gapInside = 8.0; // inside a group
  static const gapGroup = 16.0; // between groups
  static const gapSectionTop = 28.0; // above a section title (24 to 32)
  static const gapSectionBottom = 12.0; // below a section title
  static const gutter = 20.0; // screen side padding

  // ---- Buttons ----
  static const pillButton = 48.0; // primary and secondary pills
  static const pillButtonSmall = 40.0; // the "small" pill (visible; touch is 48)
  static const pillSidePad = 20.0;
  static const pillIcon = 20.0;
  static const playDisc = 48.0; // main play button
  static const playDiscBig = 64.0; // top result and big play buttons
  static const npPlayDisc = 64.0; // Now Playing main play button (for the Playing pages)
  static const iconButton = 48.0; // IconCircleButton touch target
  static const iconButtonVisible = 40.0; // the drawn circle
  static const iconButtonGlyph = 22.0; // its glyph
  static const iconButtonSmall = 36.0; // drawn size of inline buttons inside a row (touch is 48)
  static const iconButtonSmallGlyph = 20.0;
  /// Default icon size (IconTheme): 24 real dp.
  static const themeIcon = 24.0;

  // ---- Chips and filters ----
  static const chip = 40.0; // visible chip height
  static const chipTouch = 48.0; // its touch area
  static const chipSidePad = 16.0;
  static const chipGap = 8.0;
  static const chipIcon = 18.0;

  // ---- Rows ----
  static const rowH = 64.0; // MediaRow, TrackRow
  static const rowHCompact = 56.0;
  static const rowCover = 48.0;
  static const rowCoverCompact = 44.0;
  static const queueNowCover = 56.0; // the queue's now-playing cover (for the Playing pages)
  static const upNextCover = 40.0; // the Up next cover (for the Playing pages)
  static const rowGap = 12.0; // cover to text
  static const settingsRowH = 60.0; // ToggleRow, NavRow grouped
  static const settingsRowHCompact = 52.0;
  static const navPillH = 64.0; // Settings home category pill
  static const navPillDisc = 44.0;
  static const rowIcon = 24.0; // icon at the start of a settings row
  static const chevron = 22.0;

  // ---- Chrome ----
  static const miniPlayer = 64.0;
  static const miniCover = 48.0;
  static const miniPlay = 48.0;
  static const nav = 60.0;
  static const navIcon = 24.0;
  static const searchField = 48.0;

  // ---- Controls ----
  static const switchW = 48.0;
  static const switchH = 28.0;
  static const switchKnob = 20.0;
  static const segH = 40.0; // each choice in a segmented control (visible; touch is 48)
  static const sliderKnob = 22.0;
  static const sliderTrack = 6.0;
  static const tag = 32.0;
  static const tagSmall = 28.0;
}

/// Radii. Rule: no rounded rectangles; use [pill] (stadium) or circles.
class SereneRadii {
  SereneRadii._();
  static const pill = BorderRadius.all(Radius.circular(999));
  static const group = BorderRadius.all(Radius.circular(60 / 2.7));
  static const sheet = BorderRadius.vertical(top: Radius.circular(80 / 2.7));
  static const capsule = BorderRadius.all(Radius.circular(150 / 2.7));
}

/// Depth: only covers cast shadows (0 40 80 at 45%). The mockups also draw one under a
/// pop-up menu and under a song row while it is dragged; nothing else has a shadow.
class SereneShadows {
  SereneShadows._();
  static final cover = [const BoxShadow(color: Color(0x73000000), offset: Offset(0, 40 / 2.7), blurRadius: 80 / 2.7)];
  static final coverSmall = [const BoxShadow(color: Color(0x73000000), offset: Offset(0, 30 / 2.7), blurRadius: 60 / 2.7)];
  static final menu = [const BoxShadow(color: Color(0x80000000), offset: Offset(0, 20 / 2.7), blurRadius: 50 / 2.7)];
  static final lifted = [const BoxShadow(color: Color(0x8C000000), offset: Offset(0, 24 / 2.7), blurRadius: 50 / 2.7)];
}

/// Motion. Arrivals expo.out 0.5-0.7 s; colour/camera power2.inOut 0.8-1.0 s;
/// exits power3.in 0.3-0.4 s; lists stagger 60 ms.
class SereneMotion {
  SereneMotion._();
  static const arrive = Duration(milliseconds: 600);
  static const arriveShort = Duration(milliseconds: 500);
  static const arriveLong = Duration(milliseconds: 700);
  static const colour = Duration(milliseconds: 800);
  static const exit = Duration(milliseconds: 350);
  static const stagger = Duration(milliseconds: 60);
  static const quick = Duration(milliseconds: 200);

  static const expoOut = Cubic(0.16, 1, 0.3, 1);
  static const power2InOut = Cubic(0.455, 0.03, 0.515, 0.955);
  static const power3In = Cubic(0.55, 0.055, 0.675, 0.19);

  // Additions (design/MOTION.md 1-3, 12).
  static const enter = expoOut;
  static const leave = power3In;
  static const move = power2InOut;
  static const fast = Duration(milliseconds: 100);
  static const short = Duration(milliseconds: 200);
  static const medium = Duration(milliseconds: 300);
  static const long = Duration(milliseconds: 450);
  static Duration leaveFor(Duration enter) => Duration(milliseconds: (enter.inMilliseconds * 2 / 3).round());
  /// Damping ratio 0.9: 0.9 * 2 * sqrt(380) = 35.09.
  static const springMove = SpringDescription(mass: 1, stiffness: 380, damping: 35.09);
  /// Damping ratio 1.0: 2 * sqrt(1600) = 80.
  static const springEffect = SpringDescription(mass: 1, stiffness: 1600, damping: 80);
  static bool reduced(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
}

/// Resizing a type token keeps its tracking in em, like CSS does:
/// `SereneType.hero.px(72)` is 72 mockup px with the hero's −3%. (A plain
/// `copyWith(fontSize: ...)` would keep the old size's letter spacing.)
extension SereneTextSize on TextStyle {
  TextStyle px(num px) {
    final old = fontSize;
    final ls = letterSpacing;
    final size = px / 2.7;
    return copyWith(fontSize: size, letterSpacing: (old == null || ls == null || old == 0) ? ls : ls * size / old);
  }
}
