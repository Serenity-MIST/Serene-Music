# Serene: overnight report, 7 Dec 2026

## In one line
Waves 2, 3 and 4 are built and checked by tests. The phone has the app. Nothing is committed or pushed.

## How it was run (and where it differs from your plan)
- **You asked for three Wave 3 chats. I didn't make them.** The app only lets me open new chats in reply to one of your messages, and you were asleep. So I ran Wave 3 in this main chat, with one builder each for the design system, Browse, Playing, and Settings and you.
- I ran Wave 4 the same way, with two builders.
- Every builder kept to its own folders, and I checked all of their work before calling it done.

## Done

| Wave | What | Proof |
|---|---|---|
| 2 Join | Real core wired into the app and the CLI. All A2–A12 checks pass through the CLI, including live Supabase sync (a like reached a second copy in about 3 s) and "Restore everything". | 374 Rust tests (Join's run); I re-ran the api tests: 21/21 |
| 3 Design system | `app/lib/design/`: colours, Inter font, spacing, and shared pieces (song row with downloaded mark and greyed-out offline state, covers, settings rows, sheets, empty/error/loading states) | 10 tests; I fixed one crash (a page with no colour tint) |
| 3 Browse | Bottom tabs; Home online and offline (downloaded playlists first, songs that can't play greyed out); Search (works offline, includes downloads); Library with "Downloaded songs"; album, artist, playlist and mix pages; the song "more" menu | 20 tests |
| 3 Playing | Mini player (swipe to skip), Now Playing, synced lyrics (tap a line to jump), Calm mode, queue (drag and swipe), sleep timer, switch source, Car mode | 13 tests |
| 3 Settings and you | Profile (Stats and Recap shortcuts only); Stats with heatmap and per-device split; Recap; Settings with only the four categories; Private session only in Your data; Hidden songs and artists; sync and restore; passphrase | 11 tests |
| 4 Import | Paste a Spotify or YouTube link, watch it match song by song, get a report of what wasn't found | Real runs: Spotify "Today's Top Hits": **50 of 50 matched**, 1 uncertain. A YouTube pop playlist: **193 of 199 matched**, 6 not found, all listed |
| 4 Sharing | Share a song, album, artist or playlist as links (Deezer, Apple Music, MusicBrainz and others) or as an image card | 6 new core tests plus app tests |
| 4 Block artist | On the artist page, with a confirm step | app tests |
| 4 Crash log | Kept only on the phone (3 files, 256 KB each); view, copy, share or clear it in Your data › Troubleshooting | tests |
| 4 Update check | Checks GitHub releases once a day and shows a calm pill on Profile. It stays off until a GitHub repo is set (there isn't one yet) | tests |

**Final check on everything together:** the code check is clean, **128 of 128 app tests pass**, and the core api and CLI tests pass (27 + 1).

## On the phone (checked 10:43, after you unlocked it)
- The new app is installed as **`music.serene.app.debug`** (version 0.1.0-debug). It opens with the Serene dark design, and the log shows no crashes.
- Screenshots are in `plans/phone-shots/` (Profile, Home, Search, Library, Settings).
- The other icon, `music.serene.app.test`, is last night's build from Join. It still shows the old test screen. Use the **debug** one.
- **Problems the screenshots show:**
  1. **No music sources are installed in the new copy**, so search and play can't work yet. Plugins need a repo: last night Join served it from this PC. **This is the next thing to fix:** a built-in default source list, or bundling the metadata plugins.
  2. The Liked Songs picture in Library touches the left edge (padding missing).
  3. One "destroyed mutex" warning showed in the log while I switched tabs. The app kept running.
- The test APK is 239 MB, because it's a debug build carrying the core for three chip types. A release build is about 56 MB.

## Not done or not checked
- **Playing music, the lock screen, offline mode and import haven't been tried on the phone**, because of the sources problem above.
- **Playing music on the phone and the lock-screen controls are untested.**
- The cover-to-screen movement animations from the design video aren't built.
- Covers are plain gradients until real artwork is loaded.
- The logo is a simple drawn stand-in.
- Icons are standard ones, not the custom icons from the mockups.
- **Folder picker / file picker:** these need a package. Until then, adding a local music folder shows a message, and backups go to a fixed file.
- **No QR code** for linking devices yet; a text code is shown instead.
- **"Share to Serene" from other apps** isn't done.
- Signed APK: waiting for you, as agreed.

## Things worth knowing
1. **Import is very slow with MusicBrainz switched on.** MusicBrainz limits how fast it can be asked: one YouTube import ran 40 minutes and timed out. Without MusicBrainz it takes a few minutes. Worth fixing next (skip MusicBrainz during imports, or ask it less).
2. **Spotify share links:** nothing links songs to Spotify yet, because no metadata plugin gives Spotify ids.
3. **Gradle's build cache got damaged** when this session was cut off mid-build. As you asked, Serene now has its own fresh Gradle folder at `tools\gradle-home` (gitignored, about 4.7 GB, copied from the healthy parts of the old one). **Builds must set `GRADLE_USER_HOME` to that folder.** The old cache in your user folder is untouched.
4. Join's follow-ups are still open:
   - Deezer's "related songs" call is rejected
   - name clean-up rules differ between crates
   - the plugin order ignores your priority setting
   - some seeded settings are unused
   - plugins installed from a folder can't be restored
   - an empty-queue warning
   - remove the test screen before release
   - add a matcher test
5. The app has the core built for all three phone chip types now (arm64, armv7, x86_64).

## What I need from you
- **Try the app on the phone:** play a song, the lock screen, offline mode, an import.
- **Commits:** whenever you decide. Git also has no name or email set yet.
- Sign in with your real email once (I never type passwords).
- Later: a GitHub repo name for the update check, and the go-ahead for the signed APK.
