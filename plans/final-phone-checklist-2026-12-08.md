# Final phone pass checklist (8 Dec 2026)

This is the single phone pass, done by Final check only. Each section comes from that chat's final report. Phone rules: install with `install -r` only, use fake serene://auth links only, type no real details, don't touch the power key or PIN, leave other apps alone, keep Private session off.

The app id for the deep links below must match the build you installed: `music.serene.app.debug` for the debug build, or `music.serene.app` for the profile build.

## Settings and you (report 10:0x: 159 tests pass, 0 hard-coded motion, down from 61)
1. **#13 expired link.** Force-stop the app, then run `am start -a android.intent.action.VIEW -d 'serene://auth#error=access_denied&error_description=test+link' <app id>`.
   - Expect one plain message ("That sign-in link has run out…").
   - Send the link again; the message shows again.
   - Repeat with the app already open.
2. **Create account (UI only, no real details).**
   - The "New here? Create an account" toggle.
   - Inline checks: empty fields, a bad email shape, fewer than 6 characters.
   - The dialog is centred.
3. **Edit profile.**
   - Tap the avatar or the name, pick a gallery picture, Save.
   - Profile shows the name and picture, and never the email.
   - Remove picture brings back the initial.
4. **Settings.**
   - Search "fade", then tap the result: it opens the page and highlights the row.
   - All 9 categories are there, and sub-pages slide in from the right.
   - A Playback switch takes effect at once.
   - Turning Vibration off stops haptics, and it stays off after a restart.
5. **Alarm and storage.**
   - The alarm has two rows of big day circles (56 dp).
   - Set the storage limit to 4.3 GB; both Downloads pages show 4.3 GB.
6. **Downloads list.**
   - Big chips, the select and remove buttons, the download mark, the empty state.
   - Real covers here, on the alarm and on Hidden, with no random sample covers.
7. **Listening history.**
   - Go to Stats, then Listening history, then remove one play. It disappears and the stats go down.
   - Stats bars glide for week, month, year and Custom; scrubbing works.
8. **Recap.**
   - One card at a time, guess first, listening age, genres.
   - It opens from Profile → My activity.
9. **Music folders.** Adding an empty folder shows "No songs found in this folder." Remove the folder afterwards.
10. **Metadata sources dialog.** It's centred, it scrolls, and there's no double frame.
11. **TalkBack.** A Playback row reads as one item: its title, value and on/off state.
12. **Button text (§11).** Tags and the alarm's Stop button shrink their text to fit with no "…". The Recap artist name scrolls.

## Browse (final report: 266 tests pass, 0 hard-coded motion)
1. **Search "Redbone".**
   - Time to the first local rows (expect under 2 s).
   - Online results appear within about 4–5 s.
   - The local rows don't move when online results arrive.
   - "Searching online…" goes away when the search is done.
2. **"Couldn't search online · Try again" pill.** Leave Wi-Fi as it is. The pill shows only when the whole search fails.
3. **Playlist covers.** Playlists whose songs have covers show a 4-cover mosaic, not green discs. If you still see discs, note that playlist's coverUrl.
4. **Long titles.** On album and playlist pages, a long title scrolls after about 1.5 s and isn't cut off.
5. **New features.**
   - Library "+" → New smart playlist opens.
   - Long-press a playlist → Pin to Home, and it shows on Home.
6. **Download marks.** Download one song; the row shows queued, then a %, then done.
7. **Back gesture.** Going back from an album shows the predictive back preview.
8. **Search tap.** Tapping a song in Search plays only that song.
9. **Dock always visible (user, 10:30).** Scroll down and up on Home, Library and an album. The bottom dock and the mini player never hide, and the last row can still be reached above them.

## Playing (final report: 117 tests pass)
Before any frame timing: the profile app (`music.serene.app`) has no music source, so it can't play. In the app, use Music sources to add the repo (`https://raw.githubusercontent.com/Serenity-MIST/serene-plugins/main/repo.json`) and install Serene DLP 0.3.0. Use SurfaceFlinger or the Flutter timeline for frames, because gfxinfo can't see Flutter frames.
1. **Smoothness on the profile build.** Measure Now Playing open, the ring drag, previous track and Calm. On the debug build before the fixes these dropped 23%, 34%, 41% and 88% of frames.
2. **Yellow Moon's cover.** Does it load now, or does the fallback show?
3. **Layout at 360 dp.**
   - The five-chip row fits while a sleep timer runs.
   - The Bookmarks dialog has no gap above the list.
   - The car-mode pills show an icon above the label, with nothing cut off.
4. **Queue extras.**
   - The queue page shows a Suggested preview; tapping a song adds it.
   - Long-pressing repeat offers 2×, 3×, 5× and Off, and the ×N badge shows.
5. **Switch source.** The labels show Official audio, Music video, Live and so on, and the duration is never cut off.
6. **Word-by-word lyrics.** Check them on a word-timed song.
7. **Error text.** Playback errors show "Connection dropped, retrying…", never raw text.
8. **Network drop doesn't skip (user, 10:35).** You may NOT change the phone's Wi-Fi or airplane mode. Use Core's debug hook on the DEBUG app while a streamed song plays:
   `adb shell am broadcast -a music.serene.debug.NETWORK_DROP --ei seconds 20 -p music.serene.app.debug`
   - Expect the same song and position, and "Waiting for connection…" on Now Playing and the mini player, with the buffering disc.
   - core-log shows retry lines, then "recovered after N ms", and the song resumes.
   - Take screenshots during the drop and after recovery.
   - The same song stays, and "Waiting for connection…" shows.
   - When the network comes back, the song resumes from the same spot.
   - A downloaded song plays straight through the drop.

## Design (final report: 289 + 206 tests pass)
1. **Cold start.** The bloom starts within about 1 s of the tap, and Home rises under the last petals.
2. **#183 warm start.** Back out while the app is still running, then relaunch. There should be no bloom; it goes straight to Home. If it blooms, note it: the fix needs a native flag in MainActivity.
3. **Button labels on real screens,** at normal and 1.3× text.
   - Each label is whole and on one line.
   - No button has grown, been clipped or been cut off.
   - Note any label that looks very small, especially "Sign in with email" or "Download everything" in two-up pills, and "Not downloaded" in a choice row. Record which screen each one is on.
4. **Names.** A long playlist or album page title scrolls, the playing row scrolls, and the mini player still scrolls.
5. **Home "Made for you" subtitle.** One line ending in "…", not cut in half.
6. **The launcher icon.**
7. **Mini player.** The heart, the loading ring while buffering, and the play/pause morph.
8. **TalkBack on an album with 25 or more songs.** No crash, and the fast-scroll reads its position.

## Core (start-up)
(waiting for its report)

## Settings addendum
- On the account dialog, the "New here? Create an account" link is now amber. Check that it reads clearly.
- The "Create account" and "Restore on a new device" labels shrink below 70% to fit. Look at whether they're readable, or need shorter wording or a wider button.

## Found by the user and Brain during the pass (send to Playing after the pass)
- Now Playing in lyrics view: the play/pause button and its ring cover the song's total time under the progress bar. "5:0…" is cut off at the bottom right (final/playing-stall-waiting-profile.png).
- Repeat button: the "1" badge under the repeat icon (repeat-one, or the ×N count) looks off to the user. Check whether that look is intended, and show the user a cleaner option if it isn't.

## Start-up fixes for other owners (from Core's boot map, to send after the pass)
- Shell (Browse): all 4 tabs build on frame 1 (app_shell.dart:152-163, fade_through.dart:50-80), so the Library and Profile queries run at launch. Build each tab on its first visit.
- Browse: `downloadCountsProvider` (home_page.dart:217, data.dart:239-270) makes N+1 bridge calls on Home's first build. Load it after first paint, or use one count query.
- Browse: `homeLibraryEmptyProvider` loads the whole library at launch. Shelves reorder after their layout loads (home_shelves.dart:103-108).
- Settings: Profile's `statsProvider(allTime)` scans the full history at launch.
- Design: the bloom exit wraps the whole app in `Opacity` (launch.dart:274). Use a FadeTransition on the overlay only.

## Loose ends to pass on
- Core: export `generated/history_edit_api.dart` from bridge.dart. you_backend.dart imports it directly for now.
- Core: SearchResults doesn't say which plugin failed. Browse can show the "couldn't search online" pill for one failed source once Core reports per-plugin failures.
- Design: Browse is waiting on SereneTextButton for its "Change cover", "Show more", "Clear all" and "+ N more" links.
- Browse: tapping a Search result when no source is installed does nothing and shows no message. It needs a message, e.g. "Add a music source to play this".
- Now Playing redraws at 60 fps even when nothing moves, which costs battery. Owner to be confirmed (Playing or Design's ambience).
- Playing, left for later: #135 buffered arc (no buffered position yet), #100 mini player drag-follow, the Shortcut widget playlist picker (needs MainActivity), the QS tile refreshing only when the shade opens.
- Browse, left for later: albums don't grow from their cover into the page; smart playlists match only "all rules"; the grid view has no Snoozed songs tile.
