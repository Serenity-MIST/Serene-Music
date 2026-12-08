# Phone pass 2 checklist (8 Dec 2026, after the fix round)

This is one pass, done by Final check only. Phone rules are the same as before:
- `install -r` only; never uninstall and never `pm clear`
- no changes to phone settings
- fake serene://auth links only
- no real details typed
- stop if the phone is locked or the user is using it

## Builds
- **Debug app** (`music.serene.app.debug`, now named "Serene Dev" with an amber band): build and `install -r`. Use it for the hooks: the network drop and run-as logs.
- **Release build for the user:** build with `-PsereneProd=true` so the app id is `music.serene.app`, the same app the user is signed into. With no key.properties it's signed with the debug key, which matches the installed copy, so `install -r` keeps the user's sign-in and data.
  - If install -r fails with a signature mismatch, STOP. Don't uninstall; report it.
  - Check the installed copy is still signed in afterwards.
  - Measure frames and start-up on this release build. It's faster than profile; note that in the report.
- In both apps, update Serene DLP to 0.3.0 in Music sources (the Switch source kinds need it).

## Items
1. **Sync.**
   - In each app, note which account Settings > Sync shows. The user signed in only on `music.serene.app`, so the debug app's playlists were probably never pushed. Ask the user in the report to sign in on Serene Dev too. Never type credentials yourself.
   - Then check that the playlists, with their covers, appear in the release app.
2. **Stream stall.** Use the drop hook on the debug app. Expect the same song, "Waiting for connection…", and "network recovered after N ms" in core-log within seconds of the hook ending. Also check that no stall lasts minutes during normal play.
3. **Bloom.**
   - Cold start: the full bloom to "Serene Music", never cut short, smooth (frame stats).
   - Back out and relaunch with the process alive: the flower-only bloom.
   - Switching apps: no bloom.
4. **Now Playing.**
   - One swipe closes it, from the cover, the title and the lyrics.
   - The lyrics-view times aren't covered.
   - The repeat button shows the number inside the icon (option 1).
   - When paused it goes idle, so uiautomator works.
   - Calm and Now Playing frame stats.
5. **Notification.** Stop is a thin outline square.
6. **Artists.** Tapping an artist from Search, a song row and an album opens their page with their songs and albums.
7. **Playlist covers.**
   - Spotify playlists show a mosaic or song covers, not plain discs.
   - A cover the user set is kept.
   - Yellow Moon's cover.
8. **Back on Home** leaves the app. On other tabs, Back goes to Home first.
9. **Messages.** Pop-up messages show on the tabs: try a like or "added to playlist". The expired-link message shows after the bloom, cold and warm.
10. **No music source.** The message shows. Only test this if it can be done without removing the user's sources; otherwise skip it.
11. **Alarm** (from the Now Playing menu): two rows of big circles.
12. **Switch source.** After DLP 0.3.0, the labels vary (Music video, Live…).
13. **Update card.** Profile → About shows the check. With no GitHub release, expect "up to date" or "no releases". Don't install anything from it.
14. **Start-up numbers.** Cold ×3 and warm ×2 on release and debug, with the boot steps.
15. **Search.** The "couldn't search online" pill shows for a single failed source if that happens naturally. Don't break anything to force it.
16. **Browse extras.**
   - Artists open from Search, a song row, an album and Library. If one fails, capture the "api artist_page" log line.
   - A gallery photo picked as a playlist cover saves and shows.
   - A painted cover picked for a playlist saves.
   - "Added to queue" shows above the mini player on Home, Library and an album.
   - Home shelves don't jump on a cold start.
17. **Full flutter test run:** split test/design into two halves, with --concurrency=2.

## Report
Write plans/analysis-2026-12-08-round2.md with a PASS/FAIL table per item, each FAIL with its owner, and the real numbers. Send one report to Brain, release the locks, and go idle.
