# Final check, 7 Dec 2026 (13:00–13:55)

The six chats' work holds together. The app builds, every test passes, nothing crashed on the phone, and the screens I reached match their mockups in shape, colour and type. **I only got through about half the phone checks.** At 13:52 your own Spotify app was in front on the phone, so I stopped tapping it. What's left is listed at the bottom.

Side-by-side pictures: `plans/final-check/` (mockup | phone | difference). Small copies: `plans/final-check/web/`. Motion recordings: `plans/final-check/motion/`.

## 1. PC
| Check | Result |
|---|---|
| `flutter analyze` | **No issues** (also clean after my small fixes) |
| `flutter test` (whole app) | **224 of 224 pass**, 0 fail. Re-ran browse + you after my fixes: 81 of 81 pass |
| Compare tests on the PC (fake data) | 39 screens, 0.48%–6.53% of pixels differ. One outlier: `design-sleep-timer` **9.86%** |

## 2. Leftovers under `app/lib/ui/**`
- Material `Icons`/`Icon(`: **0**. `Card(`: **0**. `ListTile(`: **0**. `RoundedRectangleBorder`: **0**. `BloomMark`: **0**.
- Broken characters ("Â·", "â€¦" and similar) in `lib/` and `assets/plugins/`: **0**.
- `BorderRadius.circular`: 11 uses. All of them are pill ends (radius = half the height) or the 60 px settings group, so they're allowed.
- **Colours not taken from `SereneColors`: about 50 hard-coded `Color(0x…)` values.** Most repeat a token by value (for example `0xFFD98F32` = `amberPressed`, `0xFFDAD6CE` = `inkPressed`, `0x14F4F1EA` = `fill`). A few have no token at all:
  - Home mix capsule tints
  - the artist tint `0xFF1F7A88`
  - the Recap plum colours
  - the sync capsule green `0xFF123524`
  - `0xFF101318`
  - the Playing cover looks
  - ink at 7, 16, 20, 29 and 52% alpha

  They look right on screen, but the rule says one colour class. Owners: Browse (`browse/`), Playing (`playing/`), Settings and you (`you/`). The design system chat should add the missing tokens.

## 3. Build and install
- Debug APK built at 13:05 (Gradle 9.5 s, incremental) while I held `app/.build-lock`. Lock released afterwards.
- Installed as `music.serene.app.debug` 0.1.0-debug on A9VUCP5923403651.
- **The app ran from 13:05 to 13:54 without a restart** (same process the whole time).

## 4. Screens on the phone vs the mockups
The phone shows your real Grateful Dead / Weeknd library and the mockups show made-up songs, so the pixel figures (23–81%) mostly measure the different content. I judged each pair by eye.

| Screen | Verdict | Differences |
|---|---|---|
| Home online (05) | Layout passes | No "Made for you" mixes (too little history yet). The "This week" pill shows "2 min" with no bars and no phone/PC line |
| Search online (05) | Pass | Results took **~11 s** ("Asking your sources…" skeleton until then) |
| Library (01) | Pass | No Pinned row and no "Downloaded songs" row, because there's no data. Liked Songs padding is fixed |
| Profile (01) | Pass | — |
| Settings (01) | Pass | Search plus the 4 category pills, as in the mockup |
| Playback (02-1) | Pass | — |
| Downloads (02-2) | Pass | The data-cap slider is hidden while "Wi-Fi only" is chosen (sensible) |
| Music sources (02-3) | Small difference | With 2 sources, the two badges sit at the far left and far right (the Wrap uses spaceBetween) instead of starting from the left like the mockup's 5 |
| Sources and plugins (02-5) | Pass | — |
| Provider priority sheet (02-6) | Small difference | Last.fm, ListenBrainz and Spotify have no key but still show as normal rows. The mockup dims them with "Optional · no key added". LRCLIB (a lyrics provider) is listed under Covers |
| Your data (02-4) | Pass | — |
| Sync and restore (02-7) | **Bug** | "Weekly backups" stays on the loading skeleton for minutes when sync isn't set up. Later it showed an empty-state disc with a red dot. It needs a calm "No backups yet" line |
| Hidden (02-9) | Pass | Empty state with the logo |
| Stats (03) | Pass after fix | It said "1 plays"; fixed |
| Recap 2026 (03) | Pass after fix | It said "1 plays"; fixed |
| Album (concept video) | Pass | Round cover, title, Play/Shuffle pills, the playing row in amber |
| Artist (03) | Differences | The artist picture and the album circles are painted stand-ins, and they change between visits. Popular shows 10 songs (the mockup shows 3). "1 plays" is fixed |
| Block artist sheet (extras) | **Difference** | The sheet opens under the mini player and nav: they stay bright on top of it, outside the dark backdrop. It should cover them |
| Now Playing | Pass | Round cover with the ring track. The ring and its glow showed at 0 while paused |
| Sign in / Create account sheets | Pass | Both open as one-curve sheets with Email, Password and a full-width pill. Nothing was typed |
| Crash log | Pass | One old entry (12:34, before my build), now fixed. Details below |

**Not reached** (stopped when the phone was in use): Home offline, Search offline, Playlist on/offline, Edit playlist, Queue, Sleep timer, Alarm, Car mode, Switch source, Calm mode, Lyrics, Import report, Share sheet, the Downloads list.

## 5. Motion (screen recordings at 10 frames a second)
- **Album flying into its page:** works. The cover lifts out of the search grid and grows to the centre in about 0.5–0.6 s, and the song rows stagger in. `motion/album-flight-sheet.png`
- **Cover flying into Now Playing:** works. The mini-player cover grows into the big ring cover in about 0.4–0.5 s, and the controls fade in after it. `motion/np-flight-sheet.png`
- **Sliding nav pill and tint fades:** not recorded. The top tint did change colour to match the playing cover (teal → green → navy).

## 6. Sources on the phone
- The repo `Serene plugins` was already added (by Sources and Source maker). Installed: **Internet Archive (example) v0.2.0 "Working"** and **YouTube audio (Invidious / Piped) v0.1.0 "Slow"**.
- Settings › Music sources reads **"1 working · 1 slow"**, so the six bundled song-info plugins are not counted.
- Search "Terrapin Station Grateful Dead": results in **~11 s**. Artist page: **~7 s**.
- Skipping to the next Grateful Dead live song: playing after **~10 s** (stopwatch, including about 2 s of UI polling).
- **YouTube audio: not timed cleanly.** "Blinding Lights" played. My tap may have landed on the row below, because "Blinding Lights (Chromatics Remix)" is the one that played, and the phone was then taken over.
- **Track changed by itself:** between 13:06 and 13:07 the mini player changed from "Terrapin Station (Live)" to "Dancin' in the Streets" while paused, without my touching it. Could be another chat's queue, or the resume restore. Worth watching.
- Lock-screen controls and offline greying: **not checked.**

## 7. Sources' asks for Settings
| Ask | Done? | How checked |
|---|---|---|
| Music sources count only counts `source` plugins | **Yes** | Phone: "1 working · 1 slow" with 2 sources and 6 bundled plugins installed |
| "No music source yet" hint | **Yes, in code** | `sources_page.dart:75`. Not visible on the phone because 2 sources are installed |
| "Built in" on bundled plugins | **Yes, in code, hard to reach** | `plugin_detail_page.dart:36`. Bundled plugins don't appear in any list on Music sources or Sources, so a person can't open their detail page |
| Available plugins with Install restored | **Yes, in code** | `AvailableGroup` on both pages (`sources_parts.dart:124`). Not visible because every plugin in the repo is already installed |

## 8. Crash log
- logcat from 13:05 to 13:54: **no crashes, no ANRs, no Flutter errors** for `music.serene.app.debug`. The crash buffer is empty, and the app ran in one process the whole time.
- In-app crash log: 1 entry from 12:34, before this build: `setState() called after dispose(): _PressDipState` in `you/stats_widgets.dart`. **Fixed** (it now checks `mounted`).

## Small fixes I made (not committed)
1. `app/lib/ui/mobile/you/stats_widgets.dart`: `PressDip` doesn't call setState after the page is gone (the crash-log entry above).
2. "1 plays" → "1 play" in `you/stats_page.dart`, `you/recap_page.dart` and `browse/pages/artist_page.dart`.

These fixes are **not on the phone yet**: they need one more build and install.

## Problems by owning chat
**Settings and you (`you/`)**
1. Sync and restore: Weekly backups loads for minutes when sync isn't set up, and has no "No backups yet" line.
2. Music sources: with fewer than 5 sources, the badges spread to the far edges.
3. Provider priority: keyless providers should be dimmed as "Optional · no key added", like the mockup. LRCLIB shouldn't be under Covers.
4. Bundled plugins ("Built in") can't be reached from any list.
5. Hard-coded colours (recap plum, the sync capsule green, `0xFF101318`, and the ink alphas) should become tokens.

**Browse (`browse`, `shell`, `extras`)**
1. The block-artist sheet (and probably the other in-tab sheets) opens under the mini player and nav. It should open on the root navigator so the backdrop covers them.
2. The artist page and the album circles use random painted stand-ins that change on every visit. Give them one stable stand-in per id, or use the real image.
3. Home "This week" shows no bars with little data.
4. Hard-coded colours (Home mix tints, the artist tint).

**Playing (`playing`)**
1. On the PC, `design-sleep-timer` differs by 9.86%, the highest of all 39 compare tests.
2. The track changed while paused (Terrapin Station (Live) → Dancin' in the Streets) with no tap. It needs a look.
3. Hard-coded colours (`covers.dart` looks, the `now_playing.dart` ink alphas, the car mode pressed colours).

**Design system (`app/lib/design`)**
1. Add tokens for the colours above so the screen chats can stop hard-coding them.

**Sources (`app/assets/plugins`, `bundled_plugins`)**
1. Search takes about 11 s and an artist page about 7 s. Worth seeing which provider is the slow one.

## Still to do (needs the phone)
- Rebuild and install, to carry my 2 fixes.
- Screens not reached: offline Home/Search/Playlist, Edit playlist, Queue, Sleep timer, Alarm, Car mode, Switch source, Calm, Lyrics, Import report, Share sheet, the Downloads list.
- The nav pill slide and tint-fade recordings.
- A clean YouTube audio start time.
- Lock-screen controls.
- Downloads/offline greying.
- The phone's screen-off timeout is still set to "never" (2147483647) by an earlier chat. The original was 600000 (10 min).
