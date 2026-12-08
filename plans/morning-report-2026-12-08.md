# Morning report, 8 Dec 2026

**Short version:** a lot of code got written and tested on the PC overnight. **Nothing from round 2 is proven on the phone yet.** The new Rust core build finished at 05:34. Every chat then hit its usage limit at about 05:30 and stopped until 08:00. All chats have been restarted, and the phone checks start now, with Core first.

Nothing is committed or pushed.

---

## 1. Round 2 fixes

| # | What | Status | Why it was wrong / what changed |
|---|---|---|---|
| Sign-up | Creating an account failed | Code done, tests pass | Supabase has email confirmation on, so sign-up returns no session, and the old core treated that as an error. There's now a Create mode with three clear results: signed in, "Check your email" (with a Resend button), or a plain error. |
| 2 | Search took 28–38 s | Code done, tests pass | The main results waited for the slow "other versions" search. They now show first, and the slow part fills in later. |
| 1 | Slow start | Code done | The logo bloom starts on the first frame, and heavy start-up work runs in the background. Final check will time it. |
| 6 | Already-imported playlists | Code done, 130/130 Browse tests | Imported playlists are marked, with an **Update** button. |
| 7 | Duplicate song warning | Code done | "Already in *playlist*. Add it anyway?" |
| 9 | Painted covers | Code done | Playlists without art show a 2×2 grid of their songs' covers. The mini player and search use real covers. |
| 10 | Switch source labels | Code done | Each version has a real name, such as "Serene DLP · Official audio · 4:41". The one playing has the amber tick, and your saved choice is marked. |
| 13 | Expired link on a cold start | Code done | The message now shows when you open Profile, instead of being lost. |
| 15 | Provider order ignored | Code done | **The real bug:** the core remembered each song's last working source for 30 minutes and ignored a new order. It now forgets that memory when you reorder. |
| 17 | Storage 4.1 vs 4.3 GB | Code done | The core counted 1 MB as 1,048,576 bytes and the app as 1,000,000. Both now use 1,000,000. |
| 21 | Small buttons | Code done | The alarm day circles are now 56 dp, on two rows, and the Downloads chips and buttons are 48 dp. **Visibly** big, not hidden tap areas. |
| — | Wrong cover on the alarm screen ("55 Hits") | Code done | The alarm, Downloads and Hidden screens drew a random sample cover. They now show the real one. |

## 2. New design system (you said design isn't frozen)

- **One motion rulebook** in `design/MOTION.md`, used by every screen:
  - three curves and one set of timings, with exits faster than entrances
  - one vibration per meaning, and one Vibration switch in Settings
  - the same press feel, message pill, loading placeholders and empty screens everywhere

  *I thought this would be good because:* you asked for animation to be consistent across the whole app, and a single source is the only way to keep five chats consistent.
- **Centred pop-ups everywhere**, with no bottom sheets left (checked: 0 in the code).
- **Lucide icons**, including a new Settings gear.
- **Big Spotify-size controls:**
  - rows 64–72 dp
  - buttons 56 dp
  - chips and icon buttons 48 dp
  - the mini player and bottom bar 68 dp
  - text rows grow with the font size instead of clipping

  Before and after: `app/build/screens/compare/sizes-before-after.png`.
- **Animated pieces:** the heart (fills with a small burst, no bounce when unliking), play/pause (morphs, with a buffering ring after 300 ms), the download mark (ring fills, arrow pops) and the fast-scroll bar with a letter bubble. Frame strips: `app/build/screens/compare/motion-pieces.png`.
- **Covers:** a thin ring so dark covers don't vanish, no grey flash while loading, and tints that stay readable behind text.

## 3. New features (from your approved list, all PC-tested, not yet phone-proven)

- **Home:** a cover-tinted backdrop, swipeable "Made for you", "Jump back in", up to 6 pins (kept in step with a home-screen widget), "On this day", and a layout you can reset.
- **Search:** typo-tolerant search ("blindng lights" finds "Blinding Lights" in 99 ms across 1,500 songs), and lyrics and credits are searchable.
- **Library:**
  - picking several songs at once (long-press → Select)
  - snoozing a song for 30 days
  - 1–5 star ratings
  - smart playlists
  - skipping a song in one playlist only
- **Playing:**
  - **Lyrics:** word-by-word lyrics; a timing nudge, share and high contrast in the ⋮ menu
  - **Queue:** a "Suggested" group in the queue; swipe to remove with Undo; Save as playlist
  - **Sleep timer:** stop at the end of the song or after N songs, +5 min, and a sleep chip on Now Playing
  - bookmarks in long tracks, and a like button in the notification and lock-screen art
- **Settings:**
  - searchable Settings with 9 pages
  - Edit profile (name and picture saved to your account; Profile never shows your email)
  - Stats and Recap with count-ups and moving charts, a custom date range, and My activity
  - a Vibration switch and an optional mini player glow

## 4. Things that went wrong overnight (and the fixes)

- **Half-edited files broke other chats' test runs 5 times.** Everyone shares one folder. Every builder now has to check each file builds straight after editing it.
- **Core twice broke the app build** by naming bridge calls before generating them. Fixed, and covered by a new rule.
- **The PC sat at 100% CPU**, with about 9 test runs at once. Now one run per chat, at most 2 tests at a time.
- **Usage limits:** all five chats stopped at about 05:30 and resumed at 08:00. That's why there's no phone proof yet.

## 5. Numbers so far

- Core tests: all 7 new feature tests pass; 71 of 72 core tests; every other part of the core has 0 failures.
- Browse: 130 of 130 Library tests; 57 of 58 Home tests (the 1 failure is old wording in a test, being updated).
- Design: 74 + 67 + 11 tests on the new pieces pass.
- **Hard-coded animation code in the screens:**
  - Settings went from 61 to 6.
  - Browse: curves 5 → 0, haptics 4 → 0, no ripples or snackbars; the leftover timings are real timers; the old message calls (52 → 24) already go through the new message pill and are being removed.
  - Playing (8 curves, 5 ripples, 14 haptics) is mid-way.
  - Final check measures them all at the end.
- **Not measured yet:** start time, frame times and memory. Final check runs these on a profile build after the phone checks.

## 6. Still to do today

1. The phone turns, in this order: Core, Browse, Playing, Settings, Design, then Final check (speed and smoothness analysis).
2. The rest of the animation list in Browse and Playing.
3. History editing (#55 delete), "Suggested" picks before the queue ends (#47) and "repeat N times" (#52). These need Core's next update.
4. Filling in CHANGELOG 0.2.0 once each item is proven on the phone.

## 7. Needs you

- **Supabase:** done by you on 7 Dec (`serene://auth` is in the Redirect URLs). I wrongly listed it again. You can try a real sign-up whenever you like; I won't type real emails or passwords.
- **Search tap default:** decided 09:10. Tapping a song in Search plays only that song.
- **Start-up still long and laggy (you, 09:10):** sent to Core for a start-up investigation, measured on the profile build.
- **Commit:** when you're happy with the phone proof, say "commit" and I'll commit everything.

---

## Update 08:45: Core's phone check (first phone proof of round 2)

- **Tests:** app core tests 60/60; Rust api 79 passed, 0 failed (1 ignored); library 49/49; sync 33/33.
- **Start-up (#1):** the core is ready in 19–43 ms and the sources are ready in 93–125 ms. Android's launch time was 9.2 s on the first launch and 5.2 s on the second, **on a debug build**. Final check measures the real (profile) build.
- **Play:** the song resolves in 0.8 s, with sound 1.5 s after that.
- **Search (#2): NOT fixed on the phone.** "Redbone" still takes 10–18 s. All the time is in the source plugin's search, and the screen fires 2 searches per query. Now with Core (timeouts and showing library results at once), Browse (one search, results streaming in) and Source maker (plugin speed).
- **Switch source (#10):** the playing tick is right, but every version says "Official audio", and the row cuts off the length. Source maker is fixing the labels and Playing the row.
- **Source order (#15):** proven by a test only, because only 1 source works on this phone.
- **Storage (#17): fixed.** Shows "4.1 GB" consistently (shot fix-core-15).
- **Expired sign-in link (#13): still broken on the phone.** No message appears. Core is adding logging to find where it's lost.
- No crashes since 02:57.
