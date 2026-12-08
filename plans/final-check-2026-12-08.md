# Final check, round 2 (8 Dec 2026, 01:42–02:10)

This checks the APK installed at 01:37 (all round-1 fixes) on the NIC-LX2. Under the phone lock, a scout drove the phone and the Opus chat reviewed every picture. No settings were changed and no login details were typed.

Side-by-sides: `plans/final-check/r2-*.png` (mockup | phone | difference). Raw shots: `plans/final-check/raw/r2-*.png`. Recordings: `plans/final-check/motion/r2-*`.

> **Privacy:** don't commit or share `motion/r2-launch.mp4` / `r2-launch-sheet.png` (they show your home screen photo) or `raw/r2-notification-controls.png` (it shows other apps' notifications).

## In one line
Round 1 fixed almost everything on the list. Three big things are still open: **the launch screen sits on a plain disc for 8+ s, and the petals never appear; search took 28–38 s; and you can't seek or check the lock screen without the power key** (so the lock screen wasn't tried).

## Round-1 items
| Item | Result | Proof |
|---|---|---|
| Home mixes | **Fixed.** Daily Mix 1–3 with real art, Recently played, and "This week 1 h 22 min" | `r2-home-online` |
| Artist tap | **Fixed.** The artist name in the mini player opens the artist page; a song with two artists shows a "Go to artist" picker | `r2-artist` |
| Add to playlist | **Fixed.** It's in the song menu and opens a sheet. Left over: the "New playlist" icon still sits on a painted disc | `r2-song-menu`, `r2-add-to-playlist` |
| Ring seek | **Fixed.** Dragging a quarter of the way round the ring moved 0:12 → 0:41 on a 2:26 song | `r2-ring-seek` |
| Lyrics scroll | **Fixed.** Lyrics scroll freely by finger and come back to the amber current line after about 6 s | `r2-lyrics-scrolled`, `r2-lyrics-return` |
| Calm | **Better.** It floods out of the cover in a circle, the colour fields come from the real cover (magenta/yellow for 55 Hits), and the lyric lines drift | `motion/r2-calm-sheet.png` |
| Covers | **Mostly fixed.** Real art on Home, the playlist, artist, queue, car mode and search. The cover flight still starts from a tan stand-in disc before the real art loads | `r2-playlist`, `motion/r2-np-flight-sheet.png` |
| Launcher icon | **Fixed.** The real red blossom on a dark disc (adaptive icon with a monochrome layer) | `res/mipmap-xxxhdpi/ic_launcher.png` |
| Launch animation | **Not working.** After the tap, a plain teal disc shows for the whole 8.5 s recorded, and the petals and "Serene Music" never appeared. Cold start TotalTime is **7.7 s** | `motion/r2-launch.mp4` |
| Sign-in panel | **Fixed.** Tapping the Profile card opens Sign in with "Forgot password" and "Sign in with an email link". Nothing was typed | `raw/r2-profile-card.png` |
| Sync page | **Fixed.** No Supabase row; it says "Signed out · Ready to back up when you sign in". Weekly backups shows "Sign in to see your backups" (no endless loading). Tapping the status opens Sign in, with no raw error and no giant circle | `r2-sync`, `raw/r2-sync-tap.png` |
| Music folders | **Present** in Music sources: "No music folders yet · Add folder". Not in Library › Folders, which is for playlist folders | `raw/r2-music-folders.png` |

## Screens skipped last time
| Screen | Verdict | Notes |
|---|---|---|
| Queue (03) | Pass | "Playing from Search" puts all ~20 search results into the queue |
| Sleep timer (04) | Pass | When no timer is set it shows only the time pills; the mockup shows a running timer |
| Alarm (04) | Small bug | The song line says "The Weeknd · After Hours", but the cover is the 55 Hits art |
| Switch source (04) | **Difference** | 10 versions are all called "Serene DLP", and none is ticked as playing. The mockup ticks the playing version in amber and shows each source's health |
| Car mode (04) | Pass | Real art in the ring |
| Edit playlist (03) | Pass | Not saved |
| Share sheet | Pass | Share as text, and Share as image card |
| Downloads list (04) | Pass | The storage limit reads 4.1 GB on Settings but 4.3 GB on the list |
| Import page | Pass | Paste and Import; no import was run |
| Music sources / priority (02) | Pass | Badges now start from the left; Spotify is dimmed with "Not available · closed to new apps" |
| Nav pill | Pass | The pill slides between tabs in about 0.2 s |
| Media controls | Pass | The notification shows title, artist, seek bar and stop/prev/pause/next; the media session is active |
| Lock screen | **Not checked** | It needs the power key, which I may not press |
| Offline greying | **Not checked** | It needs Wi-Fi off, which I may not change |

## Timings
- **Cold launch:** 7.7 s (`am start -W` TotalTime). The petals never showed within 10 s.
- **Song start (Next):** about 1–2.5 s from tap to sound over 4 songs. The core log says the first sound came 0.83–0.88 s after the stream opened. Last round it was 10 s.
- **Search "Blinding Lights":** results took **28–38 s** after typing. The core's stream search took 0.6–1.0 s, so the wait is in building the results list. Last round it was 11 s. The keyboard and stray characters may have affected this, so it's worth measuring again, but it's much slower.

## Crashes
- Crash buffer: empty. The core log has no errors, only warnings (Last.fm has no key; `serene.dlp` has no getAlbum).
- The app ran in one process from launch to the end of the run.

## New problems, by owner
- **Design system / start-up:** the launch animation never starts; the plain disc shows for more than 8 s (items 22/25).
- **Browse:**
  - Search results take 28–38 s.
  - The keyboard pops up again every time you return to the Search tab.
  - Home says "Good evening" at 01:43.
  - The "New playlist" icon sits on a painted disc.
- **Playing:**
  - Switch source doesn't tick the playing version, and every version has the same name.
  - Alarm shows another album's cover.
  - The cover flight starts from a stand-in disc.
- **Settings and you:** Downloads shows the storage limit as 4.1 GB on one page and 4.3 GB on another.
- **Tooling:** `timeplay.sh` (scratchpad) still looks for "Now playing", but the label is now "Playing from …".

## Scout slip
While opening Downloads, the scout tapped Settings › Your data › **Private session on** by mistake. It switched it straight back off and checked (`raw/r2-yourdata-after.png`). The core log shows private=false for every play.
