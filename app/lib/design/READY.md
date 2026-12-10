# Serene design system: READY (v2, 7 Dec 2026)

Import one file: `import 'package:serene_music/design/design.dart';`
App: `MaterialApp(theme: sereneTheme(), builder: (c, child) => SereneFit(child: child!), ...)` (main.dart does this).
Gallery: `lib/design/gallery.dart` (`DesignGalleryApp`). Source of truth: `design/HANDOFF.md` and `design/handoff/serene-design/`.
Need something? Add a line to `REQUESTS.md`; don't edit this folder.
Status: v2 complete, all of it usable now (see `DESIGN-V2-READY.md`).

## The rules the widgets already follow
- No rounded rectangles: pills (radius = half height), circles, the settings group (tokens.css `.group`, 60 px), the sheet's 80 px top curve.
- Covers are circles. Only covers cast shadows (plus the mockup's pop-up menu and a row being dragged).
- Amber `#F2A541` only for on / progress / playing. It is NOT the Material primary any more (`colorScheme.primary` is ink), so a stray Material widget shows ink, not amber.
- Colours only from `SereneColors`. Inter only.

## What changed in v2 (screens: please switch)
| Was | Now | Notes |
|---|---|---|
| `BloomMark(size:)` (drawn stand-in) | `SereneLogo(size:)` | The real SVG logo. `BloomMark` still works (thin alias). Home greeting: 84 px, pulled 8 px left, 16 px gap (board 05 `.hello`). |
| `Icon(Icons.x)` | `SereneIcon(SereneIcons.x, size:, color:)` | 95 icons from the mockups (`assets/icons/`, list and Material mapping in `assets/icons/README.md`). Stroke 2.2, tinted with the colour you pass (or `IconTheme`). |
| `icon: Icons.x` on shared widgets | `icon: SereneIcons.x` | Shared widgets now take `Object` icons. An old Material `IconData` is still accepted and is drawn as its mockup SVG (`sereneIconFor`), so screens look right before they switch. Icons with no mockup equivalent were drawn in the same style: `pin`, `pinFilled`, `copy`, `folderPlus`, `logout`. |
| `CoverArt(gradient: SereneCovers.x)` | `CoverArt(cover: SereneCover.x)` | `SereneCover` (covers.dart) paints the layered CSS covers exactly (mean difference < 0.2/255 against Edge). Old `SereneCovers.*` gradients passed to any shared widget are swapped for the painted cover automatically. `SereneCover.x.tint` / `.base` give colours. |
| covers showed a music-note placeholder | nothing on top unless you pass `icon:` / `child:` | `CoverArt(color: SereneColors.surface2, icon: SereneIcons.folder)` is the folder disc; `CoverArt(color: SereneColors.amberFaint, icon: SereneIcons.download, iconColor: SereneColors.amber)` is Downloaded songs. |
| amber border + padding round the playing cover | `CoverArt(ring: dp(4))` | The mockup's `box-shadow: 0 0 0 4px amber`: hugs the cover, outside it. `TrackRow(nowPlaying: true)` and `TopResultCard(playing: true)` do it. |
| fixed px/2.7 for a 400 dp phone | `SereneFit` | The app is laid out 400 dp wide and scaled to the real width, so 1080 mockup px = full width on every phone (360 dp phone: 0.9x). Keep using `dp(px)` and the tokens. `SereneFit.scaleOf(context)` if you ever need the factor. |
| `style.copyWith(fontSize: dp(56))` on a tracked style | `style.px(56)` | Keeps letter spacing in em like CSS. `copyWith(fontSize:)` keeps the old size's tracking (that made "6 h 40 min" too tight). |

## Fix round 1 (7 Dec 2026)
- **Colours (all chats):** about 30 new `SereneColors`: `ink7/14/16/20/52/80`, `white`, `groundRaised`, `shadow40/45/50/55`, `calmTextShadow`, `capsuleLantern/North/Bloom/Ember` (+ `tintCapsule`), `artistTint`, `npTop`, `npMid`, `calmBase`, `calmBlob1-3`, `amberLight`, `recapWine`, `recapPlum`, `syncGlow`, `sliderCap`. `SereneCover.x.accent` / `.accent2` = the artwork's two light colours. No `Color(0x...)` in screens any more.
- **#13 message pop-up:** `showSereneMessage(context, textOrError)` = small pill at the bottom, max 2 lines, raw core errors cleaned by `sereneMessageText` (no "AnyhowException", no stack traces). `SereneScaffold` keeps every SnackBar above the mini player and nav; a custom shell wraps itself in `SereneChromeInset(height:)`. The theme's SnackBar can no longer turn into a giant circle.
- **#18 touch size:** `TrackRow`, `MediaRow`, `NavRow`, `ToggleRow` are at least 48 real dp tall on any phone (`SereneFit.minTapOf(context)`; 144 mockup px on a 360 dp phone). This makes compact lists taller than the mockups' 108-120 px rows, on purpose.
- **#17 cover tint:** `await sereneCoverColors(imageProvider)` -> `SereneCoverColors(tint, accent, accent2)` from the real artwork, cached per image (Low Tide gives #114a55 vs the mockup's #0f4a55).
- **#21 real covers:** `CoverArt(image:)` fades a first load in over 250 ms, shows an image already in memory at once (no flicker on revisits), keeps the old image while the next loads, decodes at the shown size, and shows a plain surface-2 disc (not a made-up cover) while waiting. Painted covers only when `image` is null. Precaching: precache `ResizeImage.resizeIfNeeded((size * dpr).round(), null, provider)`, the key CoverArt uses.
- **#10 / #11 icon and launch:** adaptive launcher icon from the real logo (`res/drawable/ic_launcher_*`, generated by `tool/brand/make_android_res.mjs`, old PNGs by `tool/brand/legacy_icons_test.dart`). Splash: ground with the teal disc (native, Android 12+ and older), then `SereneBoot` (main.dart) blooms the logo out of it. A cold start plays the full sequence to "Serene Music" (about 0.7 s plus a 250 ms overlay fade); a warm start (second boot in the process, or a return after the activity was destroyed) plays the flower only. Both always play to the end, and only the overlay fades: never the app. See design/MOTION.md, Launch.
- **Also:** `showSereneSheet` uses the root navigator (scrim covers the mini player and nav); `onArtistTap` on `TrackRow`, `TopResultCard`, `MiniPlayer`; `heroTag` on `CapsuleCard`, `MediaTile`, `TopResultCard`; `SecondaryButton(height:, sidePadding:)` for board 04's 90 px small pill.

## Measurements now built in (from tokens.css / the boards)
- Text: every `SereneType` style uses CSS-style even leading; null height = CSS "normal" (Inter 1.21). Fonts checked: the bundled TTFs have the same 518 glyphs, tables and metrics as the mockup woff2 files. `▸` is not in Inter (the browser borrows it from a system font): use `SereneIcons.play` at text size instead.
- `SereneScaffold`: chrome floats over the body like the mockup: mini player top at 1560, nav top at 1720 (40 px from the sides, nav 50 px off the bottom, more if the phone has a gesture bar); the body stops 220 px above the bottom, so end lists with `SereneScaffold.chromeRoom` (140 px) of padding to clear the mini player. Screen top padding under the status bar: `SereneSpace.screenTop` (30 px). Tint: `tintTop` / `tintBg` give the mockup's exact Low Tide colours (#0f3a43; #145561 -> #0d3139 -> ground).
- `MiniPlayer`: exact `.mini` layout (80 cover at 20,20; 4 px ring r46 over ink 18%; text at 136,18; 92 px disc). New: `cover:`, `heroTag:` (for the flight into Now Playing). Fill for a cover tint: `SereneColors.miniTint(tint)` (Low Tide = #123a42).
- `SereneNavBar`: 50 px icons, 28 px labels, no gap, active pill slides (0.5 s expo out) and the colour cross-fades. Default items use the mockup icons.
- `PageHeader`: back button has the ink arrow, 24 px gap; actions 20 px apart.
- Buttons: `SerenePillButton` icons 40 px (`iconSize:`), `small` = 84 px / 32 padding / 30 px text, `color:` override (e.g. surface-2 inside a surface pill). `IconCircleButton`: 44/96 icon, `iconColor:`, `iconSize:`. `SegmentedChoice`: 4 px gaps. `SearchField`: board 05 field (52 px icon, 40 px text, 3 x 48 amber caret, 72 px clear button); `settings: true` = the Settings search pill (surface, 44 px ink3 icon, 34 px).
- Labels: `SereneFitLabel(text, style:, warnBelow: 0.7)` (widgets/fit_label.dart) is used by every button, chip, segment, tag, pill, text link, dialog button and nav label (chips in a scrolling `ChipRow` keep their natural width): one line, shrinks to fit when the width is capped, always draws the whole label however small it must go (under 70% of the base size it logs a debug warning and lands in `SereneFitLabel.floorWarnings`: use shorter wording), never clips, wraps or ellipses, never changes the parent's size. `SereneTextButton(label, onPressed:, tone:)` is the text-only action (amber or ink, 48 dp tap target). Names (page header titles, the playing song's row title) scroll with `SereneMarquee`; any number of marquees may scroll at once.
- Rows: 28 px gaps everywhere including before the trailing item; duration flush right; `NowPlayingBars` = the mockup's 4-bar glyph (animated, rests at the mockup heights with `animate: false`); rank 30 px, amber when playing. `TrackRow(coverArt: SereneCover.x)`.
- Cards: `AlbumCard` = board 05 `.circ` (210 wide, name 28/1.3, 12 px gap; new `cover:`, `color:`, `iconColor:`, `iconSize:`, `heroTag:`); `CapsuleCard` = `.cap` exactly (pass the capsule tint; new `cover:`); `MediaTile` = `.tile`; `TopResultCard` = `.top-card` (48 px title); `PlayDisc` 40 px glyph; `SectionHeader` = `.t-section` with baseline-aligned count.
- Stats: `StatPill` = Home `.listen` (200 px, 72 px figure); new `ListeningBars(values:)` for its bars; new `ListeningCapsule(label, value, caption, streakDays)` = Profile "All time" (300 px, 120° tint gradient); `StreakDisc` defaults to 160 px.
- `DownloadedMark` uses the board 05 arrow (stroke 3.2). Banner size: `DownloadedMark(size: dp(56))`.

## Settings, sheets, states, marks
Matched to boards 01/02/04 (Settings home, Playback, Downloads, Provider priority, Sleep timer, empty/loading/error, Profile). All changes are additive; old calls still work.
- Text in rows uses exact CSS line heights (Flutter otherwise rounds each line up ~1 px). `SettingsGroup` hairlines draw over the row (no extra 2 px); `flush:`.
- `NavRow` (not grouped) = Settings home pill: 150 px, 104 px disc, 50 px icon, 38 px title. Grouped rows: `compact:` gives the tighter Playback / Downloads spacing (also on `ToggleRow`, `GroupLabel`, `ChoiceRow`, `SliderRow`). Pass `compact`, `icon`, `used` from the screens to get that look.
- Icons on `ToggleRow`, `NavRow`, `SereneTag`, `EmptyState` take `Object` (SereneIcons or old IconData).
- `SereneSlider` is custom: full-width track, knob on the value; `used:` (limit slider, cap colour `SereneColors.sliderCap`), `centerMark:` (balance). `SliderRow` adds `inlineLabels`, `valueMuted`, `footStart`, `footEnd`.
- `ChoiceRow`: `icon`, `background`, `segHeight`, `titleTop`; empty title hides the label.
- `SheetScaffold`: title is the 64 px page title; `smallTitle:` (40 px, Provider priority), `bodyGap:`.
- `EmptyState` / `ErrorState` sit near the top (`topGap:`), default art `SereneLogo(size: dp(280))`; `ErrorState(subtitle:)`, message 36 px ink2. `LoadingSkeleton` uses the mockup's opacity steps; `SkeletonBlock` / `SkeletonRow` take `opacity`, widths.
- `AvatarRing` 200 px, 8 px ring, surface-2 disc. `SereneTag` 64 px (`small:`). `PluginBadge(fontSize:)`. New `SettingsNote` (icon + small line). `HealthLine` is one line of text with drawn dots ("● 3 working · ● 1 slow"; Inter has no ●).
- Board 04's small pill (`.pill-btn.sm`, "Turn off") is 90 px: `SecondaryButton(small: true, height: dp(90), sidePadding: dp(36), ...)`. Plain `small` is board 05's 84 px.

## Comparison tool
How to use it: `app/tool/compare/README.md`. Short version: `node tool/compare/render_mockups.mjs` once, then a test with `compareTest('name', () => MyScreen(), mockup: '01-library')`, then open `app/build/screens/compare/name.png`.

## Files
- `tokens.dart`: `dp()`, `SereneColors`, `SereneCovers` (old), `SereneType` (+ `.px()`), `SereneSpace`, `SereneRadii`, `SereneShadows`, `SereneMotion`
- `covers.dart` (`SereneCover`, `CoverPainter`, `SereneCoverArt`), `icons.dart` (`SereneIcons`, `SereneIcon`), `glyph.dart` (`sereneGlyph`, `sereneIconFor`), `logo.dart` (`SereneLogo`, `BloomMark`), `fit.dart` (`SereneFit`)
- `serene_theme.dart`, `widgets/basics.dart` (CoverArt, ProgressRing, DownloadedMark, NowPlayingBars), `widgets/marks.dart` (SourceHealth, HealthDot, SereneTag, PluginBadge, AvatarRing, RadioMark, DayCircle), `buttons.dart`, `media.dart`, `chrome.dart`, `settings.dart`, `sheet.dart`, `states.dart`
- Assets: `assets/fonts/` (Inter 400/700), `assets/icons/*.svg`, `assets/logo/serene-logo.svg`

## Motion (unchanged tokens)
`SereneMotion`: arrive 600 ms `expoOut`, colour 900 ms `power2InOut`, exit 350 ms `power3In`, stagger 60 ms. Use `Hero` with the `heroTag:` params for covers flying between screens.

## Sizes (1.0.0, U8): normal phone sizes
Round 2 made controls big; the user found them "gigantic", so 1.0.0 brings the visible sizes back to normal (a little bigger than stock). Every touch target stays at least 48 dp: smaller shapes get an invisible hit area (`touchMinWidth`/`touchMinHeight` on SerenePressable/PressableSurface, `SereneTouchExtent`). Text: row and button 16 sp, meta 13.3, chip 14.3, caption 12.3, section 16.7. **Sizes are now in real dp on the phone**, not mockup px. The app is laid out 400 wide and scaled (0.9 on the 360 dp test phone), so:
- In a widget with a context: `SereneFit.realDp(context, SereneSizes.pillButton)` (= real dp / scale). `SereneFit.atLeastReal(context, layout, realMin)` is a floor.
- With no context (consts, defaults): `SereneSpace.x` holds the same sizes already divided by `SereneSizes.testScale` (0.9).
- Text: `SereneType` sizes are calibrated for scale 0.9 (row 17 sp, meta 14, chip 15.5, button 17.5, nav label 12, section 17.4, caption 12.7). They follow the system text scale (rows grow, never clip; no fixed line boxes any more).
- Never write a small explicit `height:` / `size:` on these widgets; leave the default.

| Token (`SereneSizes.`) | Real dp |
|---|---|
| `pillButton` (Primary / Secondary) | 48 (label 16 sp bold, side pad 20, icon 20) |
| `pillButtonSmall` (`small: true`) | 40 visible, 48 touch |
| `playDisc` / `playDiscBig` / `npPlayDisc` | 48 / 64 / 64 (touch at least 48) |
| `iconButton` (touch) / `iconButtonVisible` / `iconButtonGlyph` | 48 / 40 / 22 |
| `iconButtonSmall` / glyph | 36 visible (give it a 48 touch area) / 20 |
| `themeIcon` (IconTheme default) | 24 |
| `chip` / `chipTouch` (SereneChip, ChipRow) | 40 visible / 48 touch (text 14.3 sp, side pad 16, gap 8, icon 18) |
| `rowH` / `rowHCompact` (MediaRow, TrackRow) | 64 / 56 |
| `rowCover` / `rowCoverCompact` | 48 / 44 (gap cover to text 12) |
| `settingsRowH` / `settingsRowHCompact` (ToggleRow, NavRow grouped) | 60 / 52 |
| `navPillH` (NavRow category pill, Settings home) | 64 (disc 44, icon 24) |
| `miniPlayer` (cover 48, play 48) | 64 |
| `nav` (SereneNavBar, icon 24) | 60 |
| `searchField` | 48 |
| `switchW x switchH` (knob 20) | 48 x 28 |
| `segH` (segmented choice) | 40 visible, 48 touch |
| `sliderKnob` / `sliderTrack` | 22 / 6 |
| `queueNowCover` / `upNextCover` (Playing pages) | 56 / 40 |
| `tag` / `tagSmall` | 32 / 28 |
| `gapInside` / `gapGroup` | 8 / 16 |
| `gapSectionTop` / `gapSectionBottom` | 28 / 12 |

- `SectionHeader` now adds 16 dp above (`topGap:`) and nothing below; screens that already put a gap above it can drop theirs. Title is 17.4 sp.
- `SereneScaffold.chromeRoom` is now 80 real dp (mini player 68 + 8 gap + room). Body bottom and the mini/nav float are computed from the new heights.
- Rows (`MediaRow`, `TrackRow`, `NavRow`, `ToggleRow`, tiles, top result, Jump back in) use a minimum height, so they grow with big text.
- `IconCircleButton.size` is now nullable (null = 48 real dp). `PlayDisc.size` too (null = 56 real dp). Pass nothing.
- `AlbumCard` default cover 76 and width 84; `CapsuleCard` 124 x 184 (cover 104); `MediaTile` 64 dp tall; `TopResultCard` 104 dp tall; `MadeForYouHero` 222 tall. Home pieces: `MadeForYouItem` and `JumpBackInItem` take `List<Color>? gradient` (stand-in cover colours).
- Motion additions in `SereneMotion`: `enter/leave/move`, `fast/short/medium/long`, `leaveFor`, `springMove/springEffect`, `reduced(context)`; `colour` is 800 ms.
- Tests: `test/design/sizes_test.dart` pins all of the above on a 360 dp phone, plus no overflow at 1.3 text scale. Before/after picture: `build/screens/compare/sizes-before-after.png` (`test/design/compare/sizes_before_after_test.dart`).

## Accessibility pass (8 Dec 2026, #87 #88 #90 #91)
- Every control now has a spoken name and role. `IconCircleButton(semanticLabel:)` (falls back to `tooltip`, then a name made from the icon: Back, Close, More, Search, Add, Play...; `sereneIconLabel(icon)`). `SearchField(semanticLabel:)` (default: the hint) and its clear button is "Clear". Tabs and chips say "selected"; `ToggleRow` is one node ("Fade in, on"); `SliderRow` passes its title and value to the slider; `SereneSlider(semanticValue:)`; fast scroll is a slider "Fast scroll" that moves a page per step; headers (`PageHeader`, `SectionHeader`, `GroupLabel`, dialog and sheet titles) are marked as headings.
- `SerenePressable` gained `selected`, `toggled` and `announceWhenDisabled` (a greyed button is still announced, dimmed). `PressableSurface` gained `semanticLabel`, `button`, `selected`, `announceWhenDisabled`.
- Decorative art is hidden from screen readers: ambience, `HomeBackdrop`, skeletons, empty-state art, the grab handle, hairlines, the slider value pill, the fast-scroll bubble, the covers inside rows and cards.
- `CoverArt` new params: `semanticLabel` (null = hidden; set it to the album name where the cover is the only name), `title` (letter disc, #151), `placeholderColor` (disc behind a loading image, #147), `shadow` (two-layer cover shadow, #148) and `paused` (softer shadow while paused). `gradient` is now nullable: null means "not given". Passing `SereneCovers.lowTide` yourself counts as given and never becomes a letter disc; with nothing at all given and no title the Low Tide cover is still the fallback. Widgets that forward a gradient (`AlbumCard`, `TrackRow.coverGradient`, `MiniPlayer`, ...) now default it to null too.
- `MiniPlayer(glow:, glowColors:)`: the breathing glow round the pill (#36), off by default, only while playing, off with "remove animations".
- Text scale: nothing clamps or shrinks text except the existing caps on decorative cards (`CapsuleCard`, `MadeForYouHero`, 1.2x). Tests: `test/design/a11y/`.

## First-time hints (D1, 9 Dec 2026)
- `SereneHintTarget(id:, text:, child:, side:, hitPoint:)` (widgets/hints.dart) wraps a real button. No size, no padding, nothing visible until its hint shows. Each hint shows once, then never again; "Skip all tips" turns them all off. Put it directly round the widget, not round a `Positioned` or `Expanded`. `hitPoint` (default centre) is where a tap must land for the target to count as uncovered: give a ring or hollow shape a point on its body.
- Nothing to mount: the hint is a see-through popup route on the root navigator, so system Back closes it as "Got it" before anything under it.
- `SereneHints` (static): `hold(reason)` / `release(reason)` (the first-run steps hold), `resetAll()` (for a later "Show tips again"), `store` (a setter; the design folder has no Riverpod). Stores: `CoreHintStore` (default; device-only settings `hints.seen` and `hints.off`; any core error means all off), `MemoryHintStore` (tests).
- Hints wait for the bloom: `SereneBoot.finished` is false while a cold or warm bloom overlay is up, true when it is removed (true by default in tests).
- A hint shows only if its target is laid out, fully on screen and inside every clip, in a ticking tree, and a tap at its centre reaches it. Otherwise it is skipped, not marked seen. The same id on many widgets (song rows): only the first visible one. At most 3 in a row per screen open.
- Tests: `test/design/hints/`; pictures `build/screens/compare/hints-360.png` and `hints-1.3x.png`.
