# Waiting list (7 Dec 2026)

Nothing here has been started. The user says when to go.

## From the user
1. **Sign-in:** add "Forgot password" (a reset email) and "Sign in with an email link".
2. **Profile card:** the top card on Profile (it shows the phone, like a test profile) can't be tapped. Tapping it should open a quick sign-in panel, and once you're signed in it should show your account.
3. **Remixes and other versions** (slowed, sped up, live, covers), mostly from YouTube, found by search. Where they show is still open: in normal results, or in a song's "Other versions".
4. **Home** doesn't match the design closely enough. Compare it with board 05 and fix every difference.
5. **Song → artist:** tapping the artist name on a song (in a row, the mini player or Now Playing) should open the artist page, with their songs, albums and so on.
6. **Calm mode with lyrics** animates oddly. Compare it with the concept video.
7. **The Settings icon on Profile** looks bad. Use the mockup icon and size.
8. **"Add to playlist"** can't be found. The user's message was cut off before saying where; check the song menu, Now Playing and the queue.
9. **Home doesn't fill itself from listening:** after playing songs, Made for you, Recently played and This week stay empty. It has to work from play history.
10. **The app icon** looks bad. Use the real blossom logo as the launcher icon (adaptive icon).
11. **A launch animation:** a splash screen with the logo animation, using the motion from the concept video.
13. **Sync and restore with no project set up** (screenshot: `plans/phone-shots/bug-sync-not-set-up.png`):
    - Tapping "Not set up" shows the raw core error with a stack trace ("AnyhowException(sync is not set up … <unknown>"). Show a plain message instead, and never show core errors raw anywhere in the app (check the `guarded` helper).
    - The message pop-up is a giant circle that spills off the screen. It should be a small pill at the bottom.
    - Weekly backups keeps loading forever. It should show an empty state.
14. **Hide Supabase from users** (decided 7 Dec, and `FEATURES.md` updated):
    - Build the project URL and anon key into the app from `.env` at build time (for example with `--dart-define-from-file`), never committed.
    - Remove the "Supabase project" row, the URL and key setup, and the QR or paste-code link step.
    - Sync starts on its own after sign-in, and restore becomes "Sign in, then Restore everything".
    - Scrub every "Supabase", "project URL" and "anon key" wording from the app.
    - This makes QR scanning unnecessary, so drop it from the missing list.
15. **Seeking:** you can't seek in Now Playing, only from lyrics. The amber ring around the cover (and the mini player) must be draggable to seek, as in the mockup.
16. **Lyrics scrolling:** you can't scroll lyrics with a finger; you have to tap the line above to go up. Lyrics must scroll freely by drag. When you stop touching, they return to the current line after a few seconds, and tapping a line still jumps there.
17. **Ambience** (found by the Final check):
    - The screen colour comes from one of 9 preset looks picked by the song's id, not from the real cover art. Take the tint from the actual cover image.
    - Nothing reacts to the music as it plays.
18. **Touch size:** playlist rows are 36 dp tall, below the 48 dp a finger needs. Check every tappable row.
19. **DONE (7 Dec): Serene DLP** (`serene.dlp` v0.1.0) is on the public plugin repo (commit 746151b), and the user confirmed it plays in the app. On the PC it starts in about 4.3 s. Its ISRC matching scored "Get Lucky" at 1.000, and all 13 tests pass. Remaining: setting "Serene DLP above YouTube audio" may not change anything until the "stream order ignores priority" bug (Join follow-up) is fixed. Earlier note: it can now be **a plugin only**, with no core or app changes. On the user's connection it played full songs through YouTube's own player API (the VISIONOS client), with no token and no slow middle server. That's 3 of 3 songs, and a whole 4:41 song decoded. The bigger design in `plugins/youtube-music/PLAN.md` isn't needed for now. Risks: it hasn't been tried on the phone yet, and YouTube may block this route later, in which case it falls back to the current source. Not approved yet.
20. **Stats don't update live:** after playing songs, Stats, Profile, Recap and Home's "This week" stay the same until something forces a reload. They should refresh as soon as a play is saved, ideally while you watch. This likely has the same cause as item 9 (Home not building itself): check that plays are actually recorded and that the screens listen for changes.
21. **Real covers, kept on the phone:**
    - Covers don't stay cached; they load again each time.
    - Songs show painted stand-in covers instead of their real artwork. Always look up the original cover (album art from Deezer, iTunes or Cover Art Archive; artist photos from Deezer) and cache it on disk, so it shows offline too.
    - The painted covers are only for things that truly have no artwork: your own playlists with no songs, and mixes.
    - Owners: Core and data (finding the cover and the disk cache) and Design system (the cover widget).
12. **Made for you, new songs:** Deezer's "related songs" call is rejected, so mixes and radio can't find new songs.

## Round 2: speed (added 8 Dec 2026)
22. **Slow app start:** after tapping the app icon there's a long wait before the launch animation (the petals and "Serene Music") even begins. The animation should start straight away, with loading done behind it or after it. Measure from tap to the first frame and from tap to Home, find what blocks before the animation starts (core start-up, plugin loading, database, first build), and fix it. Only goes to round 2 if fix round 1 doesn't already fix it; check this on the phone once round 1 has finished.
24. **Painted covers still showing** (seen in `phone-shots/fix-core-7-home-offline.png`): the mini player for "Wrote A Song For Everyone" (CCR) and the "Song ANIME and R…" playlist (52 songs) still show painted covers. A playlist with songs should use its songs' covers, and the mini player should use the song's real art. 7 search albums have no cover link at all.
25. **Cold start measured:** a `serene://auth` link with the app closed took 7.9 s (TotalTime). The Design chat saw the plain disc sit for about 10 s before the petals started. This goes with item 22.
26. **Small Browse leftovers** (Browse report, 8 Dec):
    - In the Add to playlist sheet, the "New playlist" plus icon is hidden behind a painted cover.
    - Search shows about 20 album circles where the mockup shows 4.
    - On the artist page, the album circles sit tight against "Related artists".
    - Home says "Good evening" at 00:33. After midnight it should be a night or morning greeting.
    - Not tried on the phone yet, each with a passing test: saving an edit, a photo as a playlist cover, folder create, rename and delete.
27. **Settings and you leftovers** (report, 8 Dec):
    - An expired sign-in link opened with the app closed still shows no message on Profile. Profile is built offstage at start-up, so pick up the pending result when the Profile tab becomes visible, or show it from the app shell.
    - The round back button in PageHeader is 32 dp on a 360 dp screen, under 48 dp (design system).
    - Some edge-filling pills (Downloads sort/select, alarm day circles) can't get the extra touch margin without changing the layout.
    - Sign-in with a real account isn't tested. The user has to try it.
28. **From Final check round 2** (`plans/final-check-2026-12-08.md`):
    - **Search is slow again:** 28–38 s, down from 11 s last round, although the core search takes only 0.6–1 s, so the wait is in the screen's list. The keyboard also opens again every time you return to the Search tab. Round 2, high priority.
    - **Switch source:** all 10 versions are called "Serene DLP", and none is ticked as playing.
    - **Alarm** shows the wrong cover. The cover flight starts from a stand-in disc. The storage limit reads 4.1 GB instead of 4.3 GB.
    - Not checked: the lock screen and offline greying (they need the power key or Wi-Fi off).
23. **Speed in general:** make the whole app faster, including song start (4.8 s from tap to sound in round 1), screen opening and search. Measure first, then fix the slowest parts.

## From the Final check (plans/final-check-2026-12-07.md)
- **Browse:**
  - Home and Artist have small differences from their mockups
  - the Block artist sheet opens under the mini player and nav
  - stand-in covers change on every visit
- **Playing:**
  - a song changed by itself while paused
  - the sleep timer differs from its mockup by about 10%
- **Settings and you:**
  - Weekly backups spins forever when sync isn't set up
  - the source badges sit at the far edges when there are 2 sources
  - providers with no key aren't dimmed
  - Music sources has small differences from its mockup
- **Everywhere:** about 50 colours are typed straight into screens instead of coming from `SereneColors`.
- **YouTube audio (Source maker):** the cause is found, and it's the server, not the app.
  - The volunteer server the plugin uses (`yt.chocolatemoo53.com`) is very slow: 9–16 s before the first sound, then 10–52 KB/s against the 18 KB/s the stream needs. It sometimes times out, which mpv reports as "Failed to open".
  - Fixes:
    - Plugin: pick smaller audio files, and later a direct YouTube source that doesn't depend on one server.
    - Player (Playing chat): when a stream fails to open, ask the core for the next source instead of sitting at 0:00.
- **Still to check on the phone:**
  - offline mode and the greying
  - Queue, Sleep timer, Alarm, Car mode, Switch source
  - Calm mode, Lyrics
  - Import and Share
  - the sliding nav pill
  - the lock-screen controls

## Planned features not finished (audit of FEATURES.md, 7 Dec)
- **Missing:**
  - changing a playlist cover
  - Last.fm, ListenBrainz and Spotify key plugins ("Better picks")
  - a folder picker for local music
- **Fake or stub:**
  - "Edit artist info" only says "coming soon"
  - the smart radio switch saves a setting that nothing reads
  - the Better picks rows only say "Install the plugin first"
- **In the core but no screen reaches it:**
  - editing a song, album or artist
  - song credits
  - starting smart radio
  - adding local folders
  - creating, renaming and deleting playlist folders
- **Partly done:** provider priority changes the song info, but not which source plays.
- **On hold (PC):** Windows media keys, Discord presence.

## Older follow-ups
- Join:
  - the plugin order ignores the priority setting
  - plugins installed from a folder can't be restored
  - remove the old test screen
  - unused seeded settings
  - add a matcher test
- Import is slow with MusicBrainz switched on.
- Songs take 10–24 s to start. Bring that down.

## Decided
- **Row height (8 Dec):** keep 48 dp rows so they're easy to tap. The 5–9% difference from the mockups on Search, Library and Playlist is accepted.
- GitHub repo `Serenity-MIST/Serene-Music`: **public**, and empty until the user says "make a PR".
