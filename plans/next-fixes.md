# Waiting list (updated 8 Dec 2026)

Fix round 1 is finished, merged in Serenity-MIST/Serene-Music#1 and checked on the phone (`plans/final-check-2026-12-08.md`). Everything it fixed has been removed from this list. Nothing below has been started; the user says when to go.

## Speed (highest priority)
1. **Slow app start:** after tapping the icon, the plain teal disc sits for about 8–9.5 s before the petals start. Cold start measured 6.9–8.5 s (debug build). The animation should start at once, with loading behind it. First measure a release build, then find what blocks before the first frame (core start-up, plugins, database, first build) and fix it.
2. **Search is slow:** results take 28–38 s to appear, up from 11 s, although the core search takes only 0.6–1 s, so the wait is in the screen's list. The keyboard also opens again every time you go back to the Search tab.
3. **Speed in general:** songs now start in about 1–2.5 s. Measure screen opening, scrolling and search, then fix the slowest parts.

## Playlists and import
4. **Show what's playing in Library:** the playlist (or album or mix) you're playing from isn't marked in Library. Mark it the way Spotify does: an accent-coloured title and a small "playing" icon, animated while playing and still while paused. Do the same for the current song's row inside that playlist.
5. **Import progress bar:** it moves weirdly as songs are imported. It should fill smoothly and evenly, with no jumps, stalls or going backwards. Check how it counts (songs done out of total) and how it animates between updates. The animation itself is fine.
6. **Show which playlists are already imported:** in the import list, mark each one already in Serene (a tick and "Imported", maybe with its song count), and offer "Update" (fetch new songs) instead of making a duplicate copy. If possible, the playlist page shows where it came from and when it was last updated.
7. **Duplicate song warning, like Spotify:** if the song is already in the chosen playlist, ask "Already in [playlist]. Add it anyway?" with "Add anyway" and "Don't add". When adding several songs, offer "Add new ones only" or "Add all". The Add to playlist sheet also marks playlists that already contain the song.
8. **"New playlist" icon:** in the Add to playlist sheet, its plus icon is hidden behind a painted disc.

## Covers
9. **Painted covers still showing:**
   - The mini player for some songs (for example CCR's "Wrote A Song For Everyone").
   - Playlists that have songs (for example "Song ANIME and R…", 52 songs) should use their songs' covers.
   - Alarm shows the wrong cover.
   - The cover flight into Now Playing starts from a stand-in disc.
   - 7 search albums have no cover link at all.

## Playing
10. **Switch source:** all 10 versions are called "Serene DLP", and none is ticked as playing.
11. **Lyrics for live songs:** some live tracks have synced lyrics that stop early (Terrapin Station). The duration check is in, but confirm it on the phone.
12. **Visuals that react to the music:** the colours now come from the real cover, but nothing moves with the music itself.

## Sign-in and settings
13. **Expired sign-in link:** opened with the app closed, it still shows no message on Profile. Profile is built offstage at start-up, so pick up the pending result when the Profile tab becomes visible, or show it from the app shell.
14. **Real sign-in:** untested with a real account. The user tries it.
15. **Provider priority:** it changes the song info but not which source plays, so "Serene DLP above YouTube audio" may do nothing.
16. **Smart radio switch:** check that something actually reads it.
17. **Storage limit** reads 4.1 GB instead of 4.3 GB.

## Small screen fixes
18. **Greeting:** Home says "Good evening" after midnight (00:33, 01:43). Use a night or morning greeting.
19. **Search** shows about 20 album circles where the mockup shows 4.
20. **Artist page:** the album circles sit tight against "Related artists".
21. **Touch size:** the round back button in PageHeader is 32 dp on a 360 dp screen, under 48 dp. Some edge-filling pills (Downloads sort and select, alarm day circles) also need a bigger touch area.

## Still to check on the phone
22. Offline greying and the lock-screen controls. These need Wi-Fi off or the power key, so ask the user first.
23. Saving an edit, a photo as a playlist cover, and folder create, rename and delete. Each passes its test but wasn't tried on the phone because it changes the library.

## Clean-up
24. Delete the old test screen file `app/lib/core/debug/player_test_screen.dart`. It is unlinked now. Also remove the unused `playerReady` parameter in `main.dart`.
25. Plugins installed from a folder can't be restored. Remove the unused seeded settings. Add a matcher test.
26. Three unused Rust dependencies (`serene-presence` in the workspace, `tracing-subscriber` in api, `serene-types` in presence). Removing them changes frozen `Cargo.toml` files, so log it in `CONTRACT-CHANGES.md` first.

## On hold
- **Large libraries (1,000+ songs):** don't test this yet (user, 8 Dec). Later: load 1,000+ test songs and time importing, long lists, search and app start. Importing with MusicBrainz switched on is already known to be slow.
- **PC:** Windows media keys, Discord presence, PC screens.

## Decided
- **Pop-ups (8 Dec):** pop-ups appear in the middle of the screen (a centred dialog), never as bottom sheets. That includes sign-in.
- **Icons (8 Dec):** use Lucide icons everywhere, through one SereneIcons map. The Settings icon was the worst, so it's first.
- **Sizing (8 Dec):** big, easy-to-tap controls like Spotify's. Don't cram screens; secondary options go into nested pages or a dialog.
- **Row height (8 Dec):** keep 48 dp rows so they're easy to tap. The 5–9% difference from the mockups on Search, Library and Playlist is accepted.
- **GitHub:** `Serenity-MIST/Serene-Music` is public. Round 1 was merged on 8 Dec in Serenity-MIST/Serene-Music#1.
- **Supabase** is hidden from users and built in from `.env`. `serene://auth` is in Supabase's Redirect URLs.
- **Spotify "Better picks"** isn't possible; Spotify closed those features to new apps.
