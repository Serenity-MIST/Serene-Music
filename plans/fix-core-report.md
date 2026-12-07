# Fix round 1: Core and data report (7 Dec 2026)

Status: done, except two phone checks noted under "Phone proof".

## 1. Home, Stats, Profile and Recap don't fill or update (#9, #20)
**What was wrong**
- Plays **were** being saved. The phone's database had 59 plays (43 completed, 12 skipped, none private), from 10:53 to 20:33.
- Stats read them fine. The command-line tool on a copy of the phone's database showed 55 min and 59 plays, with Wind (Akeboshi) on top at 7 plays.
- The `mixes` table was **empty**. Nothing ever built the mixes. Home only reads the saved mixes, and only pull-to-refresh rebuilt them. Built by hand from the same data, 6 daily mixes came out in 0.25 s.
- No screen re-read its data after a play.
- 6 of the 59 plays were fake: "completed" with 0 seconds heard. These were streams that failed to open and were reported as finished.

**Fixed**
- The core rebuilds On Repeat, Top Songs and the daily mixes (once a day, or when missing) 2 s after each saved play. At start it also builds Release Radar.
- New change stream `library_changes`: `Plays` after each saved listen, `Mixes` after each rebuild. App side: `playsChangedProvider` and `mixesChangedProvider` in `app/lib/core/state/library_changes_provider.dart`.
- Browse and Settings-and-you were asked to watch these in their providers. That is a one-line change in their folders.
- A play with nothing heard is no longer saved.

## 2. Streams that fail to open, and the song that changed while paused
- **Before:** on an error the core asked the matcher again and got the same broken stream, so the song sat at 0:00.
- **Now:**
  - The failed stream is remembered, and `resolve_excluding` tries other sources first and never repeats a failed stream.
  - The player gets `StreamRefreshed` with the position to resume at and whether to play.
  - After 3 failed streams, or when nothing else works, it moves to the next song.
- The phone player now reports a failure when a stream:
  - fails to open
  - stays silent for 20 s
  - "finishes" more than 10 s before its end
- **Song changed while paused:** when a link broke during a long pause, media_kit jumped to the preloaded next song. The app took that as "song ended" and the core moved on. Now the jump is recognised as a broken stream, and the same song is reloaded at the same spot, still paused.

## 3. Stream source order follows the user's order
- **Before:** the matcher sorted candidates by match score. Source order only broke exact ties, so moving Serene DLP above YouTube audio changed nothing.
- **Now:** among good matches (score 0.75 or more), the user's order in Music sources decides, then score. Weaker matches come after.

## 4. Start time
- **Before:** every start searched every source, then resolved.
- **Now:** a song that already has a sure link to the top source (it came from that source's search, or the catalog linked it) is resolved straight away.
- **PC, command-line tool:** "Blinding Lights" resolved in 0.9 s through the direct link, and the whole command took 2.2 s.
- **Timing logs:** the core now logs `song ready to play ms=…` (`adb logcat -s serene`). The app logs `[serene-timing] first sound … ms` (`adb logcat -s flutter`).
- **Phone:** 4.8 s from tap to sound for a new song, 1.8 s for Next (was 10–24 s). Details under "Phone proof".

## 5. Deezer related (#12), keep playing similar, start_radio
- **Deezer:** when a song had no Deezer id (for example a YouTube song), the catalog sent an empty id, and Deezer answered "Unknown path components" (error 600).
  - The bundled Deezer plugin (now 0.1.1) looks the id up by title and artist.
  - PC check: radio from "Blinding Lights" gave 25 new songs (Rihanna, Doja Cat, Charlie Puth, The Weeknd's other songs) in 5 s.
- **Keep playing similar:** when the queue ends, or Next is pressed on the last song, the core adds smart radio songs from the last song, unless `keep_playing_similar` is false.
- **start_radio:** it already existed in the api. The Playing chat was told about it.

## 6. New api functions (all in CONTRACT-CHANGES.md, bridge regenerated)
- **Settings and you:**
  - `send_password_reset`
  - `send_sign_in_link`, `verify_sign_in_code`, `complete_sign_in_link`
  - sync now starts after every kind of sign-in
  - `friendly_error`
  - `ensure_sync_config`, plus `scripts/build-app.ps1` and `start_core.dart`, which build the Supabase project in from `.env`
  - local folder functions already existed
- **Browse:**
  - `other_versions`, `track_credits`, `editable_metadata_fields`
  - `set_playlist_cover`, `move_playlist_to_folder`
  - edits and folder functions already existed
- **Playing:** `start_radio`.

## 7. Import with MusicBrainz
- The fallback after a miss now asks only MusicBrainz, and at most 25 times per import. That is about 30 s at worst, however long the playlist is. Before, it was 2 searches per unmatched song with no cap.
- Songs still unmatched after that go to the report as "no match found".

## 8. Join follow-ups
- **Plugins installed from a folder:** Restore now says "installed from a folder, so install it again". Bundled ones come back by themselves at start.
- **Old test screen:** left in place. It is linked from files outside my folders:
  - `app/lib/main.dart` lines 11 and 122
  - `app/lib/ui/mobile/shell/app_shell.dart` lines 8 and 103
  - `app/test/core/debug/test_tones_test.dart`
  - `pubspec.yaml` line 74
- **Unused seeded settings:** a new migration, `0003_drop_unused_default_settings.sql`, removes 8 unused `audio.*` and `privacy.*` rows that are still at their defaults.
- **Matcher test:** new `core/crates/matcher/tests/fallback.rs` with 4 tests (fallback to the next source, link candidates, import call counts).

## Tests
- `serene-api`: 43 passed. This includes new tests for the change stream, fallback with resume position, and a failure while paused staying paused.
- `serene-matcher`: 10 + 4 + 22 passed.
- `serene-library`: 48 passed.
- `serene-sync`: 19 passed.
- `flutter analyze`: no issues.

## Phone proof (NIC-LX2, debug build from `scripts/build-app.ps1`, 8 Dec 00:06–00:18)
This phone (Honor) hides app lines from logcat, so the core and the player now also write their timing lines to `files/core-log.txt`. Read it with `adb exec-out run-as music.serene.app.debug cat files/core-log.txt`.

- **Core start:** 98 ms.
- **Mixes built at start:** 79 ms. Before, the `mixes` table on the phone was empty.
- **Mixes built after the first start** (from the phone's database):

  | Mix | Songs |
  |---|---|
  | On Repeat | 11 |
  | Your Top Songs 2026 | 51 |
  | Daily Mix 1 | 24 |
  | Daily Mix 2 | 32 |
  | Daily Mix 3 | 25 |
  | Daily Mix 4 | 1 |
  | Daily Mix 5 | 1 |
  | Daily Mix 6 | 23 |

  The 23–32 song mixes have new songs from Deezer. Earlier, built from the same history without the Deezer fix, the mixes had 1–4 songs.
- **Home** (`plans/phone-shots/fix-core-1-home-filled.png`): Made for you (Daily Mix 1–3), Recently played, and "This week 1 h 19 min · On this phone".
- **Daily Mix 2** has 32 songs (`fix-core-2-daily-mix-32-songs.png`).
- **Profile** shows 1 h 20 min all time and a 2-day streak (`fix-core-3-profile.png`).
- **Plays saved:** the log shows `play saved … seconds=38` at 00:16:11, then `mixes rebuilt ms=105` 2.1 s later. The next play was `seconds=99`, then a rebuild 2.1 s later. The database now has 76 plays. No new "completed with 0 s" plays.
- **Start time, tap to first sound:**

  | What | Before | Now | Breakdown |
  |---|---|---|---|
  | A song with no saved source link ("The Third Week in the Chelsea", from Daily Mix 2) | 10–24 s | **4.8 s** | core ready 2.5 s (search 1.2 s + Serene DLP link 1.25 s), then 2.0 s to first sound |
  | The Next button | — | **1.8 s** | stream remembered, ready in 8 ms; 1.1 s to first sound |
  | Resuming a song with a sure link | — | — | ready in 16 ms |

- **Live refresh:** Browse and Settings-and-you already watch `playsChangedProvider` / `mixesChangedProvider` (`browse/providers.dart`, `you/you_providers.dart`), and those are in this build.
- **Not proven on the phone yet:**
  - I didn't capture a before/after screenshot of Profile changing while open. The user started using the phone, so I stopped, as the rules say. The pieces are proven separately: the play is saved, the `Plays` change is sent (api test), and the providers re-run on it.
  - The source fallback wasn't seen on the phone. Serene DLP never failed during the test. It is covered by api tests: resume at the same position, skip after 3 failures, and a failure while paused stays paused on the same song.

## Caveats
- `plugin-sdk/plugins/deezer` still has the old plugin, and `sync-bundled.mjs` would copy it back over the fix. The same change and version bump are needed there.
- APKs built without `scripts/build-app.ps1` have no sync.

## Fix round 2 (8 Dec): extra items from the Brain
Code was written by serene-builder subagents and reviewed here.
- **Covers (#21):**
  - The core no longer lets a video frame beat real cover art, and merges no longer wipe covers.
  - Artist photos are now stored, and missing artwork is filled in the background when a song plays.
  - New disk cache in `app/lib/core/images/cover_image.dart`: `sereneCoverImage`, `sereneCoverImageOrNull` and `precacheCovers` (365 days, 2000 files).
  - Browse and Playing use it already.
- **Other versions (#3):** `ProviderSearchQuery.versions`; `other_versions` asks the source plugins first.
- **Related songs:** these now come from every related plugin in parallel (8 s each), alternating between plugins with duplicates removed.
- **Sync:** `sync_now` and `snapshots` return at once when sync isn't set up or the user is signed out.
- **Removing a folder:** `remove_local_folder` removes that folder's `local_files` rows through a cascade.
- **Lyrics:**
  - Synced lyrics have to fit the track's length, so a live version no longer gets a short version's lyrics; it falls back to plain lyrics or none.
  - Cached lyrics are checked again.
  - The LRCLIB plugin is now 0.1.1.
- **Android:**
  - The manifest has READ_MEDIA_AUDIO and a `serene://auth` deep link.
  - MainActivity has `requestAudioPermission`, `initialLink`, `onLink` and `openAppSettings`.
  - The Dart side is `app/lib/core/device/device_links.dart`.
  - The sign-in and reset emails send `redirect_to=serene://auth`, which the user has added to the Supabase list.
  - `file_picker` was added, and the player test screen was unlinked from main.dart.
- **Tests:** 152 passed, 0 failed (api 46, catalog 29, lyrics 41, matcher 36). Sync passed 19 + 1. `flutter analyze` is clean.
- **Build:** core for 3 ABIs at 01:14 (12:49), APK at 01:14, installed on the phone.

### Phone proof, round 2 (01:15–01:17)
- Core start 163 ms, mixes rebuilt in 82 ms, "song ready to play" in 43 ms on a saved pick.
- **Covers online:**
  - Home: `phone-shots/fix-core-4-home-online.png`
  - Search: `phone-shots/fix-core-5-search-online.png`
  - Album: `phone-shots/fix-core-6-album-online.png`
  - Real covers show. Daily Mix 2 and some search rows still show a painted placeholder.
  - The disk cache went from 11 files (5.9 MB) to 50 files after opening Search and one album.
- **Covers offline** (Wi-Fi off, mobile data already off, app restarted, `ping` showed "Network is unreachable"):
  - Home: `phone-shots/fix-core-7-home-offline.png`
  - Search: `phone-shots/fix-core-8-search-offline.png`
  - Album: `phone-shots/fix-core-9-album-offline.png`
  - Every cover that showed online on these screens showed offline from the disk cache. Home: all 4 Daily Mix covers. Album: its cover.
  - Offline search shows 22 albums: 15 have a real cover and 7 show the painted placeholder. Those 7 rows also show the placeholder online, so they have no cover link at all; none of them is a cache miss.
  - The disk cache held 51 covers at the end.
  - Daily Mix 2 had no cover at 01:15. It had one at 01:18, filled in by the background artwork fill.
- **Sign-in link:**
  - `am start -a VIEW -d serene://auth?test=1` with the app closed: Status ok, MainActivity started, TotalTime 7945 ms.
  - A second link sent while the app was open went to the running app (singleTop).
  - No real login details were typed.
- **Audio permission:**
  - Music sources → Add folder → picked Music → the Android prompt "Allow Serene Debug to access music and audio" appeared (`phone-shots/fix-core-10-audio-permission-prompt.png`).
  - I tapped Allow. `READ_MEDIA_AUDIO: granted=true` and the folder was added (`fix-core-11-permission-granted-folder-added.png`). I removed the test folder afterwards.
  - Bug for Settings and you: an empty folder then says "Allow music access in Android settings" (`describeScan`, music_folders.dart:118). I told that chat.
- **Sign-in link result after a cold start:** the app handles the link before Profile is listening, so the result was lost. `device_links.dart` now keeps it (`pendingSignInLinkResult`, `takeSignInLinkResult()`), with "That sign-in link didn't work. Try again." as the fallback text. Settings and you will read it when Profile opens. Analyze is clean and the 5 tests pass; not yet seen on the phone.
- The user said the phone use at 01:17 was a mistake, so I continued at 01:18. Wi-Fi is back on.
