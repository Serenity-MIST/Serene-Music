# Serene motion and feel rules

The one rulebook for how Serene moves, responds and feels. Every chat uses these pieces and values. **No screen sets its own durations, curves, haptics or snackbars.** If you need something that isn't here, ask the design chat to add it.

Written 8 Dec 2026 for batch 2 (items 93–184 in `plans/feature-research-2026-12-08.md`). The code lives in `app/lib/design/` and is exported from `design.dart`. The **Code** column names what to call. Every piece here has landed (8 Dec 2026, about 05:00).

## 1. Curves (#93)
| Name | Use for | Curve | Code |
|---|---|---|---|
| **enter** | Things arriving: pages, dialogs, rows, pills | expo-out `Cubic(0.16, 1, 0.3, 1)` | `SereneMotion.enter` |
| **leave** | Things going away | power3-in `Cubic(0.55, 0.055, 0.675, 0.19)` | `SereneMotion.leave` |
| **move** | Things moving from A to B while on screen: the nav pill, the segmented thumb, reorders | power2-in-out `Cubic(0.455, 0.03, 0.515, 0.955)` | `SereneMotion.move` |

Only these three curves are used. Colour and opacity changes use **enter** or a plain linear fade.

## 2. Durations (#94, #95)
| Name | ms | Use for | Code |
|---|---|---|---|
| **instant** | 0 | The pressed look on touch-down (#126) | n/a |
| **fast** | 100 | Small fades, hint text, the pressed look fading back (150) | `SereneMotion.fast` |
| **short** | 200 | Icons, toggles, switch, chips, snackbar rise, dialog in | `SereneMotion.short` |
| **medium** | 300 | Page content swaps, tab fade-through, sheets and lists entering | `SereneMotion.medium` |
| **long** | 450 | Big moves: the hero growing into a page, the mini player opening | `SereneMotion.long` |
| **colour** | 800 | Tints and ambience crossfading to a new cover | `SereneMotion.colour` |

- **Leaving is about two thirds of entering:** use `SereneMotion.leaveFor(d)`. Enter 300 means leave 200, and enter 200 means leave 150 (#95).
- **Ceiling:** nothing runs over 600 ms except the cover flight, Calm, the ambience and the launch bloom.

## 3. Springs, for anything you fling (#102)
| Kind | Stiffness | Damping ratio | Code |
|---|---|---|---|
| Movement: the mini player drag, swipe rows, dragging a dialog away | 380 | 0.9 (a slight settle, no bounce) | `SereneMotion.springMove` |
| Effects: fades and colour | 1600 | 1.0 (no bounce) | `SereneMotion.springEffect` |

## 4. Stagger (#104–#106)
- Rows and tiles arriving together come in one after another, **50 ms apart**, rising **10 dp** with a fade, on the **enter** curve over **medium**.
- At most **8 items** are staggered; the rest arrive with the 8th.
- It plays **once**, on first show. Scrolling never re-plays it, and coming back to a page doesn't either.
- Code: `SereneStagger`, `SereneRise`, `SereneStagger.delayFor(i)`.

## 5. Specific moves
| Moment | Rule |
|---|---|
| **Centred dialog** (#101) | Opens: fade in while scaling 0.90 → 1.0 over 200 ms, enter curve; the background dims to about 50% with a soft blur. Closes: a 150 ms fade only. Code: `showSereneDialog`, or the old `showSereneSheet`, which now shows the same dialog. |
| **Tabs** (#96) | The nav pill slides (move, medium). Only the page content fades through: out 100, in 200. |
| **Settings sub-pages** (#97) | Slide in from the right, medium, enter; leave to the right, about 200 ms. |
| **Launch** (#180–182; the user, 8 Dec) | The bloom is Serene's signature and is never removed, shortened or skipped. The native splash and the first Flutter frame are identical. **Cold start** (first open): the full sequence of disc, petals, inner flower, the "Serene" letters and "Music", about 0.7 s. **Warm start** (reopened while the process still lives): the flower blooming only, with no words. Both **always play to their end**: they are never cut short when Home is ready early, never on a tap, and never skipped. Then the overlay alone fades out (250 ms) while Home rises 10 dp underneath. Home itself is never faded. If start-up is slow, the last frame breathes gently until Home is ready. Switching apps and coming straight back plays nothing. |
| **Hints** (D1) | First-time tip: the dim and the bubble fade in over short (200 ms) on the enter curve while the bubble rises 8 dp; leaving is leaveFor(short) (about 133 ms) on the leave curve. Reduced motion: no rise, a plain fade over fast (100 ms). No haptics. A hint comes about 700 ms after its screen settles, the next about 350 ms after Got it. Code: `SereneHintTarget` (hints.dart). |
| **Heart** (#82) | Fill and one small burst in under 500 ms. No bounce when un-liking. |
| **Download done** (#172) | The ring fills, then the arrow pops 100 → 115 → 100% over 250 ms. |
| **Empty-state petal** (#164) | One petal drifts once and stops. Never loops. |

## 6. Press and control states (#125–#130)
| Piece | Rule | Code |
|---|---|---|
| **Pressed look** | No spreading ripple. The pill or row fills to surface-2 on touch-down, within one frame and with no 100 ms delay, and fades back over 150 ms on release. The action fires on lift. | `SerenePressable(onTap:, onLongPress:, shape:, color:, pressedColor:, haptic:, semanticLabel:)`. Design widgets move onto it as the sizing pass lands. |
| **Press depth** (#84) | Buttons sink to 97% scale while held, returning over 150 ms. | built into `SerenePressable` |
| **Switch** (#127) | The knob stretches a little wider while it travels, over 200 ms; the track fades to amber. | `SereneSwitch(value:, onChanged:)` (controls.dart) |
| **Segmented choice** (#128) | The thumb slides between options like the nav pill, over 250 ms on the move curve. | `SereneSegmented<T>(segments: [SereneSegment(value, label)], selected:, onChanged:)` |
| **Nav icons** (#129) | The active tab has a thicker stroke plus the pill; Lucide has no filled icons. The stroke cross-fades over 150 ms. | in the nav bar |
| **Slider** (#130) | The knob grows while held, and a small value pill with steady-width numbers shows above it. | `SereneSlider(value:, onChanged:, onChangeEnd:, divisions:, valueLabel:)` |

## 7. Vibration (#80, #81, #169–#171)
One vibration per meaning, fired **on the same frame** as the visual moment (the heart fills, a threshold is crossed), never after an animation ends.

| Meaning | When | Code |
|---|---|---|
| **confirm** | Like, add to playlist, download done. lightImpact then successNotification (Android CONFIRM, API 30+; the plain tap is the fallback below that) | `SereneHaptics.confirm()` |
| **reject** | A failed action | `SereneHaptics.reject()` |
| **dragStart** | A drag or reorder begins | `SereneHaptics.dragStart()` |
| **tick** | Each step on a dial or slider (sleep timer, seek steps), and a swipe threshold. Thinned automatically when steps come faster than about 1 every 50 ms. | `SereneHaptics.tick()` |
| **toggle** | Switches and segmented choices | `SereneHaptics.toggle()` |

- **No vibration for automatic events:** song changes, timers ending or downloads finishing in the background.
- **One "Vibration" switch** in Settings → Look and feel turns them all off. `SereneHaptics.enabled` is set by Settings.

## 8. Messages and confirmation (#166–#168)
- **Snackbar pill:** sits just above the mini player. It rises 16 dp with a fade over 200 ms. It stays 4 s, or 7 s when it has an action such as Undo. Only one shows at a time; a new one replaces the old.
- **Wording:** name the thing and offer a way there, for example "Added to Evening Calm · View".
- **Confirm in place:** a small change confirms where it happened, for example a tick on the row, before reaching for a snackbar.
- Code: `showSereneMessage(context, message, {String? action, VoidCallback? onAction})`. Flutter's floating SnackBar reveals upward from its bottom edge with a fade (200 in, 133 out) instead of a fixed 16 dp rise, and only lets the durations be set.

## 9. Loading and empty (#85, #160–#164, #89)
- **Short waits get no loader.** Skeletons appear only after **300 ms**, and once shown they stay at least **300 ms**, so they never flash.
- **Skeleton shapes** follow Serene: round cover circles and pill text bars. A slow, faint sweep (1.5 s, ink at 4–8%) passes over them. Skeletons fade into the real content over 200 ms.
- **Late results never shuffle rows already on screen.** New items add below, or wait.
- **Empty states:** a soft line of text and one clear button, with a petal that drifts once. For example: "No downloads yet. Find something to keep."
- Code: `SereneSkeleton(child:)` with `SereneSkeletonRow` / `SereneSkeletonTile` / `SereneSkeletonShape`; `SereneLoading<T>.future(future:, builder:)` or `SereneLoading.flag(loading:, builder:)` (the 300/300 rule); `SereneEmptyState(message:, actionLabel:, onAction:)`. Content already on screen is never replaced by a skeleton again.

## 10. Numbers, titles and spacing (#154–#159)
- **Steady-width numbers** for all times, counts, timers and stats: `style.tabular` (a getter on `TextStyle`, text_format.dart).
- **Natural times:** "3:07", not "03:07"; hours only when needed. "1 song" and "12 songs". Lengths as "1 h 12 min". Code: `sereneDuration(Duration)`, `sereneLength(Duration)`, `sereneCount(n, singular, [plural])`.
- **Scrolling titles:** song, album, artist and playlist names that don't fit in a title place keep scrolling. Title places are Now Playing, the mini player, page headers and the playing song's row (see §11). They wait 1.5–2 s, scroll at about 30 dp/s, pause 1 s at the end, leave about a 40 dp gap, and have soft faded edges. More than one can move at once, for example the mini player and the playing row (the user, 8 Dec). They stop while you're touching the screen. In dense list rows a title ends in a plain "…", and long-pressing it shows the full title in a small centred dialog. Code: `SereneMarquee(text, style:, scroll: true)`; pass `scroll: false` for the plain ellipsis that keeps the long-press.
- **Spacing on a 4 dp grid:** 8 dp inside a group, 16 dp between groups, 24–32 dp above a section title, 12 dp below it. Code: `SereneSpace`.

## 11. Sizes (the user, 1.0.0, U8: "a little bigger", not gigantic)
Normal phone sizes, a touch bigger than stock. **What you see** shrank in 1.0.0, but **what you can tap is still at least 48 dp** everywhere: the hit area extends invisibly around smaller shapes (`touchMinWidth`/`touchMinHeight`, `SereneTouchExtent`).

| Control | Visible | Touch |
|---|---|---|
| Main pill buttons | 48 dp | 48 |
| Small pills | 40 dp | 48 |
| Chips | 40 dp | 48 |
| Round icon buttons | 40 dp circle, 22 dp glyph | 48 |
| Segmented choices | 40 dp thumb | 48 |
| Play disc / big / Now Playing | 48 / 64 / 64 dp | ≥ 48 |
| Rows | 64 dp (compact 56), 48 dp covers | – |
| Settings rows | 60 dp minimum (compact 52) | – |
| Mini player | 64 dp, 48 cover, 48 play | – |
| Nav | 60 dp, 24 dp icons | – |
| Search field | 48 dp | – |
| Home "Made for you" card | about 160 dp | – |

Text came down only slightly (body 16 dp, meta 13.3, chip 14.3, button 16). We don't use DESIGN.md's literal 1080 px type, because it gives 12 dp body text.

Exact tokens: `SereneSizes`, listed in `app/lib/design/READY.md`.

**Rows that hold text get a minimum height, never a fixed one** (`ConstrainedBox(minHeight: …)`, not `SizedBox(height: …)`). Then text grows the row instead of spilling out at large font sizes (#90). Fixed heights are only for things with no text, such as covers, icons and dividers.

**Names scroll, button labels shrink, sizes never change** (the user, 8 Dec, firm):
- **Names.** Song, album, artist and playlist names in title places that don't fit keep scrolling with `SereneMarquee`. They are never shrunk and never cut off with "…". Title places are:
  - the mini player title
  - the Now Playing title and artist
  - page headers
  - the playing song's row
- **Button labels.** This covers buttons, chips, segments, pills, tags, dialog buttons and nav labels. The control keeps exactly its current size, and the label stays on one line and scales down to fit inside the padding (`SereneFitLabel`). A label is never scrolled, never cut off, and never grows the control. The whole label always shows: it shrinks as far as it needs to, and is never clipped or cut off. Anything under 70% of the normal size is flagged, and its owner gives it shorter wording. Chips in a sideways-scrolling row keep their natural width, since the row scrolls. Screen readers always get the full text.
- **Dense list rows** (search results, library rows) keep the one-line ellipsis, except the row of the song that's playing, whose title scrolls.
- The shared pieces enforce these rules. Feature screens use them rather than a raw `Text` in a hand-made button or title.

## 12. Remove animations (#86, #179)
When the phone's "remove animations" setting is on (`MediaQuery.disableAnimationsOf`):
- every move becomes an instant change or a fade of 100 ms or less
- no stagger, cover flight, bloom or breathing
- the Calm blobs and the ambience become a still colour wash
- the record spin and the scrolling titles stop

Every design piece already follows this. Screens that animate on their own check `SereneMotion.reduced(context)`.

## 13. Covers (#144–#153)
- **Colours:** 2–3 colours from each cover, with saturation held down. Ink text contrast is checked before use. They're read off the main thread from a tiny copy of the cover. Code: `sereneCoverColors`.
- **Loading:** covers fade in over 150–200 ms on a disc already painted in their colour, never a grey flash. They're decoded at the size shown.
- **Edges:** a two-layer shadow (wide and soft, plus tight), slightly tinted, softer when paused. A 1 px hairline ring (ink at 8%) so dark covers don't melt into the background.
- **Missing cover:** a gentle colour disc made from the title, the same colour every time, with its first letter.
- Code: `CoverArt`; all of this is built in.
