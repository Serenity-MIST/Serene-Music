# Overnight notes, 8–9 Dec 2026 (Brain's running log for the morning report)

## Behaviour changes the user should know about
- **Search: tapping a song plays just that song** (Browse, batch 1 Search items). A new setting chooses "its album" or "its artist" instead. Needs the user's OK on the default.

## Found and fixed during the night
- Core builder wrote app code before regenerating the bridge, which broke the app build for every chat. Reverted, and a rule was added: no new bridge names in Dart before regeneration.
- Browse Home builder named a class `KeepAlive`, which clashed with Flutter's own and broke the build. Renamed to `HomeKeepAlive`. Rule: keep every file compiling between edits.
- Storage limit 4.1 vs 4.3 GB (#17): the core used 1,048,576-byte MB while the app used 1,000,000. The core is switching to 1,000,000.
- Source order ignored (#15): the core cached each song's last good source for 30 min and ignored a reorder. The cache now clears when the order changes.
- Ring-seek gave a double buzz at drag start: fixed.
- Extras screens overflowed at 360 dp and 1.3× text after the bigger sizes. Fixed by wrapping and growing rows, with tests (app/build/screens/artist-360-1.3x.png).
- Queue rows were 4.7 px too tall for their fixed height after the text-size change, failing 9 queue tests. Changed to minimum heights in the queue and sleep pop-ups.
- Wrong cover on the alarm screen ("55 Hits"): Settings' alarm, Downloads and Hidden lists drew a sample cover picked from the song id. They now look up the song and draw its real cached cover, like Playing does.
- Start-up timing clash: plugin install vs core boot. Core makes the plugin calls wait for the boot load, with no added delay.

## Consistency baseline (Final check, before the shared motion pieces)
Outside app/lib/design:
- Curves.: 12
- animation Duration(: 63
- InkWell/ripples: 4
- direct HapticFeedback: 8
- SnackBar: 3
- old toast(): 29
- zero-padded times: 8
- pressables under 48 dp: 2
- bottom sheets: 0

## Needs the user
- Supabase: set the Site URL to serene://auth, then try a real sign-up and sign-in.
- The Search tap default (above).

## Core status 04:03 (Core's report, not yet phone-proven)
- Bridge regenerated at 04:03. api tests: 64 passed, 6 failed, all in new batch 1 code (typo search ×2, duplicates/covers, snooze, smart playlists, history import). Sign-up, profile, source label and storage tests pass.
- Per-crate runs all 0 failed: sync 30, mixes 19, matcher 38, catalog 45, lyrics 33, downloads 34, library 48.
- Android core build from scratch: about 30–40 min.

## Changelog candidates from Core (add once proven)
Added: clear sign-up result + resend; the confirm link opens the app; display name + picture on the account; Home pins; On this day; snooze 30 days; "Already imported" + Update; duplicate check; playlist covers from songs; smart playlists; ratings; skip in one playlist; history import (Spotify, Takeout) + .m3u; typo-tolerant search incl. lyrics + file names; searchable credits; word-by-word lyrics; local and downloaded lyrics; genre and mood mixes; resume on headphones; pause rules; skip silence; fade on play/pause; notification like; lock-screen art + blur; bookmarks.
Changed: instant first draw while plugins load; decimal MB/GB; real source names + playing tick; "feat." split out.
Fixed: generic sign-up error; source order ignored; painted covers in the mini player and search; cold-start sign-in link error lost.
Removed: the old player test screen.

## Design's motion system landed (about 05:00), proof at app/build/screens/compare/feel-pieces.png
Changelog candidates:
- Added: one motion and feel system for the whole app (curves, timings, haptics, press feel, switch, segmented choice, slider, skeleton loaders, empty states, scrolling titles, steady numbers, message pills): design/MOTION.md.
- Added: centred pop-ups in place of bottom sheets.
- Changed: icons are now Lucide, the settings gear included.
- Added: a reactive ambience on Now Playing and Calm.
- Added: Home pieces (cover-tinted backdrop, swipeable Made for you, Jump back in).
- Changed: the start-up bloom plays at once and is formed in 0.7 s.
- Fixed: the New playlist icon and the back button touch area.
Still landing: bigger sizes in every design widget, SerenePressable in every row and button, the heart, play/pause, download mark and fast scroll.

## Hard-coded motion before the batch 2 migration (the chats' own counts)
- Playing: 8 curves, 5 ripples, 14 direct haptics, 28 durations (some are real timers), 0 snackbars or toasts.
- Settings and you: 61 leftovers across 20 files in lib/ui/mobile/you.
- Browse (browse + shell + extras): before Curves 5, Duration( 19, Haptic 4, toast 52 → now Curves 0, Haptic 0, InkWell 0, SnackBar 0; Duration( 17 left are timers/timeouts; 24 toast calls go through the showSereneMessage wrapper and are being removed.
- Design's new pieces: 74 tests pass.
- Browse: long-press on a song opens its menu again, and "Select" starts multi-select.

## Browse: round 2 playlist items done (130/130 tests on the PC, not yet on the phone)
- #6 already-imported marking + Update; #7 duplicate warning; #9 playlist covers from their songs (2×2); long-press menu with "Select" for multi-select.
- Vibration setting applied at launch (app shell).
- Typo search: 99 ms on 1,500 songs with lyrics (release build, PC; matching only, no DB reads). The 'no results' failure was the test library lacking any 'Blinding Lights' song, not a search bug. Real songs were added to the test data; the search code is unchanged. A new test checks that 'blindng lights' finds them. Lyrics need correct spelling (deliberate). All 7 features_api tests pass.
- Playing batch 1 (PC tests, not yet on the phone): word-by-word lyrics (#38); bookmarks for songs over 10 min (#34); sleep chip on Now Playing (tap opens it, long-press adds 5 min) (#49); heart follows likes made elsewhere.
- Listening history editing (#55): Core is adding recentPlays, deletePlay (synced) and playsByDay in its next bridge update, after its phone turn.
