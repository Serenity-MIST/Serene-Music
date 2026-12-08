# Feature batch 1 (8 Dec 2026, the user's go-ahead)

The user said: "add all that you recommend and options that won't conflict", plus new Settings pages for anything that needs a setting. Numbers refer to `plans/feature-research-2026-12-08.md`. Ideas 93 and up (UI and animation) follow once that research is in.

Build this **after** each chat's round 2 fixes. Same rules as `plans/fix-round-2.md`: builders write the code, each item is tested and proven on the phone, and each is listed in the morning report with a one-line reason.

## Not doing (they clash or aren't ready)
- **29, 30 (wavy or waveform seek bar):** Serene's seek is the amber ring around the cover. A second seek bar would clash.
- **41 (lyric translation):** there's no free translation source yet.
- **50 (several saved queues):** adds clutter for little gain. Revisit later.
- **65 (volume per output):** waits on the equaliser.

## Big, clear controls (user, firm)
Don't nudge touch areas up by a few dp. Make controls **properly big, like Spotify's**: big, clear and easy to hit. If a screen loses its looks because of it, **redesign the layout** so it looks good with big controls, rather than keeping small controls to save the look. The design chat sets the sizes, and every screen adopts them.

## Who builds what (the lead chat; others help where named)

**Core and data:** 3, 4 (mood picker, L, build last), 5, 8, 10, 16, 17, 19, 23, 24, 26, 31, 34, 38, 39, 44, 47, 51, 52, 54, 56, 58, 61, 62, 63, 64, 68, 69, 70, 79
- It also provides storage for 1 (pins) and 75.

**Browse:** 1, 2 (merge with "Jump back in"), 6, 7, 9, 11, 12, 13, 15, 18, 21, 22, 25, 71, 78
- It also builds the screens for Core's 3, 4, 5, 8, 10, 16, 17, 19, 23, 26, 31, 68, 69.

**Playing:** 27, 28, 32, 33, 35, 37, 40, 42, 43, 45, 46, 48, 49, 53, 72, 73, 74, 75, 76, 77, 92
- It also builds the screens for Core's 34, 38, 47, 52.

**Settings and you:** 14, 55, 57, 59, 60, 66, 67
- It also builds the screens for Core's 54, 56, 58, 61, 62, 63, 64, 70, 79.

**Design system:** 20, 36, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91
- It also provides the pieces for the others' screens.

## New Settings pages (Settings and you owns these)
The current pages are Downloads, Playback and so on. Add nested pages so no screen is crammed, each with big rows and controls:
- **Playback:** fade on play and pause (64), skip silence (63), resume on connect (61), pause rules (62), autoplay and suggestions off (67), when the queue ends (47)
- **Lyrics:** small preview under the cover (42), high contrast (92), timing offsets (43, reset)
- **Library and files:** ignore short files (24), split "feat." artists (23), what tapping a search result plays (11), search result types (14)
- **Listening history and stats:** when a play counts (54), edit history (55), import history (68), backup with play counts (70)
- **Notifications and widgets:** a like button in the notification (72), a quiet downloads notification (79), lock-screen cover blur (77)
- **Look and feel:** the mini player glow (36), haptics on or off (80), follow "remove animations" (86)
- **Settings search** (66) at the top of Settings.

Each chat tells Settings and you which setting keys its features read.
