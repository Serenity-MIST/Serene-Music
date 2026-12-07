# Fix round 1 (7 Dec 2026): who does what

Started on the user's "open the fix chats". The full waiting list, with item numbers, is `plans/next-fixes.md`. The Final check report is `plans/final-check-2026-12-07.md`.

## Rules for every chat
- Read `CLAUDE.md` and `design/HANDOFF.md`. Use graphify first.
- **Only edit the folders you own** (below). If you need something in another chat's folder, message that chat or the main chat.
- **Core API:** the Join stage is over, so new `api` functions are allowed now. Record each one in `CONTRACT-CHANGES.md` (what, why, who uses it). The Core and data chat owns `core/` and the generated bridge, so ask it for new functions.
- **Done means it works on the phone,** with a screenshot or a short screen recording as proof, plus side-by-sides with the mockup for anything visual. Run analyze and the tests for your own folders.
- **Builds:**
  - `JAVA_HOME=tools\jdk17`, `GRADLE_USER_HOME=tools\gradle-home`
  - hold `app/.build-lock` while building; one APK build at a time
  - run builds in the background, never cut them off
  - your own `CARGO_TARGET_DIR=core/target/<chat-name>`
- **Phone:**
  - hold `app/.phone-lock` (write your chat name in it) while you install or tap through screens, and delete it when you're done
  - the debug app is `music.serene.app.debug`
  - never enter the PIN, never send the power key, never touch other apps
  - if the user is using the phone (another app is in front), stop and wait
- **Colours:** about 50 colours are typed straight into screens. The design chat adds any missing ones to `SereneColors` first. Then each screen chat swaps the typed colours in its own files for `SereneColors`.
- No commits, no pushes, no Claude attribution.
- Report done / not done / proof. Caveats go in the report.

## Chats

### Core and data (new chat)
**Owns:**
- `core/**`
- `app/lib/core/**`, including the generated bridge, the player and state
- `app/assets/plugins/**` (the bundled plugins)

**Items:**
- **#9 and #20:**
  - Home, Stats, Profile and Recap don't fill from listening and don't update live.
  - Check that plays are recorded and that mixes and stats are rebuilt.
  - Give the app a change stream it can listen to.
- **#12:** Deezer's "related" call is rejected. Fix it so mixes and radio find new songs.
- **Provider order:** stream source order must follow the user's priority (the Join follow-up).
- **Smart radio:**
  - Make the core read `keep_playing_similar`.
  - Give the app a `start_radio` it can call.
- **When a stream fails to open:** move to the next source on its own, instead of sitting at 0:00.
- **Song changed by itself while paused:** find out why and fix it.
- **Start time:** bring the 10–24 s down, and measure it.
- **Import:** slow with MusicBrainz switched on.
- **Join follow-ups:**
  - plugins installed from a folder can't be restored
  - remove the old test screen
  - unused seeded settings
  - add a matcher test
- **New functions for the other chats:**
  - sign-in (forgot password, email-link sign-in, sync starting after sign-in)
  - remixes and other versions
  - edits, credits and playlist folders
  - local folders
  - the cover colour (#17)

### Design system (existing chat)
**Owns:**
- `app/lib/design/**`
- `app/assets/**`, except `app/assets/plugins/**`
- `app/android/app/src/main/res/**` (the launcher icon and splash)

**Items:**
- **#10:** the app icon. Make it an adaptive launcher icon from the real blossom logo.
- **#11:** a launch animation. Use the logo motion from the concept video, with a native splash that hands over to it smoothly.
- **#18:** tappable rows must be at least 48 dp tall. Fix the shared row widgets.
- **#13:** the message pop-up is a giant circle that spills off the screen. Make it a small pill at the bottom.
- **#17:** a helper that takes the tint from the real cover image, for the Playing chat to use.
- **Colours:** add the missing ones to `SereneColors` first, then tell the other chats.

### Browse (existing chat)
**Owns:** `app/lib/ui/mobile/browse/**`, `shell/**`, `extras/**`

**Items:**
- **#4:** Home must match board 05 exactly.
- **#5:** tapping the artist on any song opens the artist page.
- **#8:** "Add to playlist" in the song's "more" menu, Now Playing's menu and the queue. Ask the Playing chat about the last two.
- **#3:** an "Other versions" row in Search (remixes, slowed, live, covers). It needs a core function and the Source maker's plugin support.
- **Final check items:**
  - Artist differences from its mockup
  - the Block artist sheet opens under the nav
  - stand-in covers change on every visit
- **Missing features:**
  - changing a playlist cover
  - creating, renaming and deleting playlist folders
  - editing a song, album or artist (replace the "coming soon" message)
  - song credits
- Swap the typed colours in your files.

### Playing (existing chat)
**Owns:** `app/lib/ui/mobile/playing/**`

**Items:**
- **#15:** seek by dragging the amber ring, and on the mini player.
- **#16:** lyrics scroll freely by finger, return to the current line after a few seconds, and tap to jump.
- **#6:** the odd animation in Calm mode with lyrics. Match the concept video.
- **#17:** the tint comes from the real cover, using the design chat's helper. Add some gentle movement while music plays.
- **Sleep timer:** fix its differences from the mockup.
- **Smart radio:** a start action, using the core function.
- Swap the typed colours in your files.

### Settings and you (existing chat)
**Owns:** `app/lib/ui/mobile/you/**`

**Items:**
- **#1:** "Forgot password" and "Sign in with an email link" (with core functions).
- **#2:** the Profile card can be tapped. It opens a quick sign-in panel, and after sign-in it shows your account.
- **#7:** the Settings icon on Profile. Use the mockup icon and size.
- **#13:** never show raw core errors (fix the `guarded` helper). Weekly backups shows an empty state when there are none.
- **#14:** hide Supabase completely:
  - Build the URL and anon key in from `.env` at build time, never committed. The build files that need changing belong to the Core and data chat (`app/lib/core`), so agree it with them.
  - Remove the "Supabase project" row, the setup and the link-code steps.
  - Restore becomes "Sign in, then Restore everything".
- **Final check items:**
  - the badge spacing with 2 sources
  - dim the providers that have no key
  - Music sources' differences from its mockup
- **A local music folder picker** (with a core function).
- **Better picks rows:** make them work once the Source maker's plugins exist.
- Swap the typed colours in your files.

### Source maker (existing chat)
**Owns:** `plugins/**` and the public plugin repo.

**Items:**
- **#3:** return remixes and other versions (slowed, sped up, live, covers) from Serene DLP, so they can be searched.
- **Better picks plugins:**
  - Last.fm and ListenBrainz
  - Spotify only if its API still allows it
  - the user's keys go in plugin secrets
- Make sure Serene DLP is tried on the phone, using `app/.phone-lock`.

## After all chats report
The Final check chat runs again across everything, finishes the checks it didn't get to, and reports with side-by-sides.
