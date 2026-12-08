# Phone pass 2, 8 Dec 2026 (14:28 – 15:20)

**Builds (both after Core's 14:23–14:27 core):**

| Build | App id | Built | Installed (`install -r`) |
|---|---|---|---|
| Debug ("Serene Dev") | `music.serene.app.debug` | 14:29 | yes |
| Release (`--android-project-arg=sereneProd=true`, debug key) | `music.serene.app` | 14:38 | over the user's copy, **Success** (signature matched) |

- After the install the release copy is **still signed in as SerenityMIST**, with stats intact (`final-r2/r2-00-release-signed-in.png`).
- Serene DLP was already **v0.3.0 in both apps**, so there was nothing to update.
- **The release build is left installed and in front, as asked.**

**Screenshots:** `app/build/screens/phone/final-r2/` (34 files). Anything showing the home-screen photo, the keyboard photo, private notifications or the user's email was cropped or deleted.

**Network caveat:** the internet was slow and flaky for most of the pass. Ping to 8.8.8.8 ran 175–565 ms, while Wi-Fi signal was fine (RSSI -62, 234–433 Mbps). The core log has repeated `realtime stopped … os error 103` lines.

**Blocked at the start:** at 14:30 the phone showed "unauthorized" to adb. It was authorised again at 14:37.

## PASS / FAIL

| # | Item | Result | Numbers / evidence | Owner if FAIL |
|---|---|---|---|---|
| 1 | Sync | **FAIL (partial)** | Both apps are signed in as SerenityMIST, so the user is already signed in on Serene Dev and doesn't need to do it. The debug log says `first upload of everything finished rows=20114` (14:45). Release shows 5 playlists (Inkani yakdala, LO-FI, Song ANIME and Random, Maskandi new new, Phonk). The debug app's Inkani kphela, Old school maskandi, Weird and My NCS are **missing on release**. Release says "synced now"; debug says "syncing · Can't reach the internet right now". It may just be the bad network, but 4 playlists hadn't arrived after 35 min. Both devices show as "Phone" in the stats ("Phone 2 h 19 min · Phone 28 min"). | Core (sync) |
| 2 | Stream stall | **FAIL** | Debug hook, 20 s, sent at 15:15:47. Waiting started at 15:15:53 and the drop ended at about 15:16:07. Retries ran at 15:16:19 and **15:16:59 (40 s gap)**, and the next sound came at **15:17:11, about 64 s after the network came back**. **No "network recovered after N ms" line.** Same song, same position (1:36). "Waiting for connection…" shows on the mini player (PASS). Normal play on release also sat on "Pink + White · Waiting for connection…" for 30 s or more at 15:11, on the slow network. Better than round 1 (about 4 min), but not "within seconds". | Core (player) |
| 3 | Bloom | **PASS / FAIL / PASS** | **Cold (release):** the bloom starts about 0.8 s after the tap and runs in full to "Serene Music", then Home rises (PASS). **Back, then relaunch with the process alive:** the **full bloom with the text** plays, not flower-only (FAIL; WARM, TotalTime 439 ms). **App switch:** no bloom, HOT 176 ms (PASS). | Design |
| 4a | One swipe closes Now Playing | **PARTIAL** | Swipes on the cover and the title close it. **Two swipes on the lyrics view did not close it** (it stays on Now Playing lyrics). | Playing |
| 4b | Lyrics-view times not covered | PASS | "0:10" and "9:08" are clear of the button. The time on the main view is clear too. | |
| 4c | Repeat number inside the icon | PASS | The "1" sits inside the icon. A long-press on Now Playing just cycles repeat; the ×N choices only come up on the queue page. | |
| 4d | Paused, goes idle | PASS | uiautomator works paused. SurfaceFlinger presents no frames while paused. | |
| 4e | Frames (release) | PASS | See the frames table. Calm is fixed. | |
| 5 | Notification Stop | PASS | A thin outline square (cropped shot). | |
| 6 | Artists | PASS (partial) | **From Search:** the page has popular songs and albums, after about 8–10 s on this network. **From a song row ("Go to artist"):** PASS, about 8 s. **From an album:** not tried. **From Library:** Artists lists followed artists only, and there are none. Search shows two separate "Childish Gambino" artists, and the Artists filter returned nothing for "Redbone Childish Gambino". | |
| 7 | Playlist covers | PASS / FAIL | Release playlists show real covers (LO-FI, Anime, Maskandi, Phonk), not plain discs (PASS). Inkani yakdala shows a painted disc; I can't tell whether the user set it. **Yellow Moon and all Akeboshi songs still show the sunset stand-in cover** (FAIL). | Core / Browse (covers) |
| 8 | Back on Home | PASS | Back on Home leaves the app and the process stays alive. Back on Library, Profile and Search goes to Home. | |
| 9 | Messages | PASS (partial) | **Expired link:** the message shows after the bloom, cold and warm (PASS; it failed in round 1). **"Added to queue":** shows above the mini player on Search. **Like:** shows **no message** (the heart fills). That may be intended. | Settings (if likes should show a message) |
| 10 | No music source | SKIPPED | It would mean removing the user's sources. | |
| 11 | Alarm | PASS | Two rows (Mon–Thu, Fri–Sun) of big circles, about 56 dp. | |
| 12 | Switch source | **PARTIAL** | For Redbone, 1 of 7 versions says "Live" and the other 6 say "Official audio". One of those is a 2:43 cut of a 5:27 song. Every row shows "slow". Emaphupeni shows "No other versions found". | Source maker (DLP) |
| 13 | Update card | PASS | "Could not check: No releases found for that repo". Nothing installed. | |
| 14 | Start-up | PASS | See the start-up table. | |
| 15 | Search pill | SEEN | "Couldn't search online. Try again" showed on its own for "Childish Gambino" on the slow network. Not forced. | |
| 16 | Browse extras | PARTIAL | **"Added to queue"** shows on Search (Home, Library and album not tried). **Home shelves:** no jump in the 5 fps cold-start recording. **Gallery or painted playlist cover:** skipped; it would change the user's real synced playlists or show their photos. | |
| 17 | Flutter tests | **1 FAIL** | 1379 pass, 1 fail. | Settings |

On item 17, the one failure is `test/ui/you/sign_in_message_test.dart` "evidence: showSereneMessage from above the Navigator has no Scaffold…". It expects an AssertionError, but the message now works, so the test is out of date. It's an uncommitted file. Delete it or flip it.

**Test runs:**

| Part | Files | Result | Time |
|---|---|---|---|
| Outside `test/design` | 96 | 738 pass, 1 fail | 4:43 |
| `test/design` half 1 | 32 | 464 pass | 1:05 |
| `test/design` half 2 | 32 | 177 pass | 1:08 |

## Start-up (`am start -W`)

| Build | Cold ×3 | Warm (Home key, HOT) ×2 |
|---|---|---|
| **Release** | **865 / 689 / 738 ms** (first after install: 940) | **189 / 120 ms** |
| Debug | 4739 / 4578 / 4424 ms | 158 / 178 ms |

- **Debug boot steps:** rust_lib_loaded about 1.40 s, core_ready 1.67–1.84 s, player_ready about 2.6 s, first_frame 4.54–4.99 s, home_data_ready 4.67–5.12 s, deferred_done about 8.9 s.
- Release isn't debuggable, so there's no core-log there.
- For comparison, the round 1 profile build was 1.65 s cold.
- **Release is faster than profile.** Use these numbers as the real ones.

## Frames (SurfaceFlinger, 60 Hz, release build)

| Scenario | Janky | Round 1 (profile) |
|---|---|---|
| Ring drag | **0.0%** | 1.6% |
| Previous track | **0.0%** | 1.6% |
| Lyrics open / steady | **0.8% / 0.0%** | 0.8% / 1.6% |
| Calm open / steady | **0.0% / 0.0%** | **24.1% / 39.4%** |
| Now Playing open | 39% over 2.3 s (note) | 1.6% |

On Now Playing open:
- The open itself (first 0.5 s) had 4 janky intervals out of 21.
- After that the screen settles at a steady **about 44 fps** (a 33 ms cadence) while playing, rather than 60 fps or idle. That looks like a throttle, not jank. Playing should confirm it's intended.

## Memory (`dumpsys meminfo`)

| App | TOTAL RSS | Graphics |
|---|---|---|
| Release, in front | **291 MB** | 65 MB |
| Release, background | 221 MB | 40 MB |
| Debug, background | 474 MB | 44 MB (233 MB private other, from JIT) |

## Other things seen

- **Release lyrics view:** the last lyric line runs into the progress bar.
- **Paused Now Playing:** the accessibility label reads "Emaphupeni | 2:59 |  / ", so the time values are missing.
- **Now Playing menu:** every item still appears twice to TalkBack (round 1).
- **Restore screen (Settings):** the "Signed in as <email>" line runs under the ring's check badge.
- **Search:** the first tap on a local result right after Enter didn't play; the second tap did.

## What I changed on the phone

**Installs:** debug and release, both with `install -r`.

**In the release app:**
- Played Emaphupeni, Redbone and others.
- Repeat cycled and set back to off.
- Liked Redbone, then unliked it.
- Added "Redbone" (3:25) to the queue.
- Searched "Childish Gambino", "Yellow Moon" and "Redbone Childish Gambino" (these are now in recent searches).

**In the debug app:**
- Played Iyabiza Lendoda and ran the drop hook.
- Opened the Restore screen by mistake and backed out without pressing Restore.

**Not done:** no uninstall, no `pm clear`, no phone settings changed, no details typed, Private session left off. The locks are released.
