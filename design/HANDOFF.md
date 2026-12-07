# Serene design handoff: build the phone app to match these files

This package is the source of truth for how the Serene phone app looks and moves. Build what is shown here. Don't restyle it, don't simplify it, and don't swap in Material defaults.

## What's in the package

| Path | What it is |
|---|---|
| `DESIGN.md` | The rules and tokens: colours, type, sizes, motion, navigation, the downloads model and the Settings structure. **Read it first.** |
| `videos/serene-concept.mp4` | 33 s concept video: Calm mode, Now Playing with the ring and lyrics, Home, Search, Album, and the logo. |
| `videos/serene-settings.mp4` | 53 s Settings walkthrough: Profile → Settings → Playback → Downloads → Music sources → Your data → Hidden songs. |
| `mobile/0X-*.html` | Static mockups of every phone screen. Open `mobile/01-library-profile.html` in Chrome and use the pills at the top to move between boards. |
| `mobile/tokens.css` | Every colour, size and shared part in CSS. Map it straight to Flutter. |
| `mobile/fonts/` | Inter 400 and 700. Bundle these in the app. |
| `mobile/previews/b1–b5.png` | Pictures of the five boards, for a quick look. |
| `concept-video/`, `settings-video/` | The HyperFrames source of both videos. Each screen's exact markup and timing is in `compositions/*.html`, and `SPEC.md` says what happens when. |
| `logo/serene-logo.svg` | The red plum-blossom app logo. |

## Screens and where to find them

| Board | Screens |
|---|---|
| Concept video | Calm mode, Now Playing (round cover with progress ring, lyrics), Home, Search, Album |
| 01 | Library, Profile (Stats and Recap shortcuts only), Settings (search and 4 categories only) |
| 02 | Playback, Downloads, Music sources, Your data, Sources and plugins, Provider priority sheet, Sync and restore, Restore on a new device, Hidden songs and artists |
| 03 | Artist, Playlist, Edit playlist, Queue, Stats, Recap 2026 |
| 04 | Downloads (managed list), Car mode, Sleep timer, Alarm, Import report, Switch source, Empty / Loading / Error |
| 05 | Home, a playlist and Search, each shown online and offline |

## How to turn mockup pixels into Flutter

- Mockups are drawn at **1080 px wide**. Divide by **2.7** to get dp. For example, a 110 px pill is about 41 dp, the 60 px gutter is about 22 dp, and 36 px text is about 13.3 sp.
- Open a board in Chrome DevTools to read exact sizes. Match them; don't eyeball them.
- Colours are in `DESIGN.md` and `tokens.css`. Put them in one `SereneColors` class, with no other colours anywhere.

## Things that must not change (where builds usually go wrong)

1. **No rounded rectangles anywhere.**
   - Pressable things are pills (`StadiumBorder`) or circles (`CircleBorder`).
   - Covers and avatars are circles.
   - Grouped settings sit inside one pill-shaped group.
   - Bottom sheets have one big curve on top (radius about 30 dp).
   - Never use `RoundedRectangleBorder` with a small radius, a Material `Card` or a default `ListTile` look.
2. **Covers are circles, never squares.** Now Playing has a big round cover with the progress as an **amber ring around it**. There is no straight progress bar under a square cover.
3. **Amber `#F2A541` is the only accent.** It marks what's playing, progress, and switches or choices that are on. It never appears as a Material primary colour on other things. The logo red `#D71A20` is for brand moments only.
4. **The cover sets the colour.** The top of each screen fades from the playing song's dark cover tone into `#0B0D10`.
5. **The nav is a floating pill:** Home, Search, Library, Profile, with the active tab in its own pill. The mini player is a pill above it. Don't use the Material `BottomNavigationBar` look.
6. **Inter only**, at the sizes in the Type table. Nothing a person must read is under 28 px (about 10.4 sp).
7. **Shadows only on covers.** There is no glow, glass or elevation on anything else.
8. **Motion follows DESIGN.md:**
   - Arrivals use `easeOutExpo` over 0.5–0.7 s.
   - Colour and page moves use `easeInOutQuad` over 0.8–1.0 s.
   - Exits use `easeInCubic` over 0.3–0.4 s.
   - Lists stagger by 60 ms.
   - Objects travel between screens (hero transitions) instead of cutting. Watch both videos for the feel.
9. **Settings structure:**
   - The Settings screen shows only search and four category pills.
   - Each category page holds its switches, sliders and choices right on the page.
   - Only the big things listed in `DESIGN.md` open a further page.
10. **Downloads:**
    - There is no offline mode switch and no downloads tab for listening.
    - Downloaded songs get a small amber arrow mark.
    - Offline, songs that aren't downloaded go grey (35%) and are skipped.

## How to check the build

Put a phone screenshot of each screen next to the matching mockup phone or video frame. They should match in shape, colour, size and spacing. Any difference is a bug, unless the user asked for it.
