# Serene Music for Windows: the plan

Written 24 Dec 2026. Status: **proposal, nothing built yet.** Costs nothing: GitHub builds and hosts it for free.

## What you get

- A real PC app: sidebar, wide pages, mouse and keyboard. Not the phone app in a big window.
- The same account, library, playlists, history and sources as the phone, live in both directions.
- `SereneMusic-<version>-windows-setup.exe` on the same GitHub release as the phone files, built by the same version bump.
- The app updates itself from those releases, as on the phone.

It needs Windows 10 or 11, 64-bit. It installs for the current user only, so it never asks for an administrator password.

## What we already have

| Part | State |
|---|---|
| Rust core (library, sync, sources, downloads, lyrics, stats) | Made to run on Windows; `Windows` is already a device type. Test compile: a test build of it for Windows compiled with no code changes |
| Player (`media_kit`) | Supports Windows, and its Windows sound library is already in `pubspec.lock` |
| Release workflow | Has a Windows job, switched off (`if: false`). It is out of date: it doesn't build the Rust core or put the sync keys in |
| App state and data (214 providers) | Reusable, but it lives inside `ui/mobile` |
| PC screens | None. `app/lib/ui/desktop/` holds only a README |
| `app/windows/` project | None |

## What must change for Windows

| Today (Android) | On Windows |
|---|---|
| Start-up asks for Android's external storage folder, which would stop the app starting | Use the app's own data folder; downloads go to `Music\Serene`, which can be changed |
| Core is told "android" and "Phone" | "windows" and the PC's name |
| Sound goes out through `opensles` / `audiotrack` | Windows' own output (`wasapi`) |
| Notification and lock screen controls | Media keys and the Windows media overlay. First choice `audio_service_win`: it plugs into the handler we have. It is only version 0.1.0, so it gets tested first; `smtc_windows` is the fallback |
| Equaliser is Android's | mpv's own equaliser filter, same presets |
| AI keys locked with an Android key | Locked with Windows' own protection for the signed-in user (DPAPI) |
| Sign-in token kept in a private app folder | Same file, also locked with DPAPI |
| `serene://auth` email links | The installer registers `serene://`; a second launch hands the link to the open window |
| Update downloads an APK | Downloads the setup file, checks its SHA-256, runs it, reopens Serene |
| Alarm, home widgets, car, voice, recording watch, metered data | Not on Windows. Their settings are hidden, not shown greyed out |

Every Android call must be checked so that a missing one never causes an error on the PC.

## How it should look and behave

`design/DESIGN.md` stays in charge: round covers, pills, amber only for what's playing or on, colour from the cover. `design/DESIGN-DESKTOP.md` will add the PC layout.

**Layout**

```
┌──────────────┬──────────────────────────────────┬───────────────┐
│ Search       │                                  │ Queue or      │
│ Home         │  Page: playlist, album, artist,  │ lyrics        │
│ Library      │  search results, stats...        │ (can close)   │
│ ──────────── │                                  │               │
│ Playlists    │  Songs as a dense list:          │               │
│ and folders  │  title, artist, album, length    │               │
├──────────────┴──────────────────────────────────┴───────────────┤
│ cover, song   ◄◄  ▶  ►►   progress      lyrics  queue  volume   │
└─────────────────────────────────────────────────────────────────┘
```

- **Narrow window:** the right panel closes first, then the sidebar becomes icons with labels on hover and focus. Smallest size 800 × 560.
- **Now Playing:** the big round cover with the progress ring, lyrics beside it. Calm mode fills the screen.
- **Mouse:** right-click menus, double-click to play, Ctrl and Shift to pick several songs, drag songs into playlists, scroll wheel on volume.
- **Keyboard:** Space play/pause, Ctrl+←/→ previous/next, Ctrl+↑/↓ volume, Ctrl+F or Ctrl+K search, Ctrl+L like, Alt+← back, Esc closes. Everything reachable with Tab, with a visible focus ring.
- **Closing the window** quits the first time and offers "Keep playing in the tray" as a setting.

**The unslop check.** We use [unslop-anything](https://github.com/erkamyaman/unslop-anything) to judge the app. Its catalogue covers phone and web, not Windows, so we use the general rules and add the Windows points above. Main rules for Serene:

1. Nothing in the way of playing music: no pop-ups, no "Welcome back" headings, no AI button where search belongs.
2. True words only: a failed load says it failed and what to do. Never "Something went wrong", never an empty list instead.
3. Lists come first. No row of stat tiles on Home, no cards inside cards, no icon in a tinted square on every row.
4. No glow, glass, purple gradients or hover-grow. Motion only where it explains a change.
5. Works at 200% text size, with the keyboard alone and with a screen reader.
6. **Signature:** the progress ring round the cover.

*Where it disagrees with your design:* it flags Inter as the only font and weight 900. Those are your brand choices in `DESIGN.md`, so they stay and are recorded as accepted.

**How we judge it:** each screen is reviewed from the real running app at 800, 1280 and 1920 wide. Pass mark: 21 out of 24 and no critical findings. Speed is measured in a release build, never guessed.

A first scan of today's phone code gave 44 possible hits, not yet checked one by one: 22 lists that may draw every row at once, 8 vague error messages, 8 heavy weights, 3 fixed text sizes, 2 "welcome back", 1 sparkle icon. The PC app must not copy the real ones. Fixing the phone is a separate job, if you want it.

## Building and publishing

One version bump makes one release with both apps:

```
version in app/pubspec.yaml changes on main
        ├── Android job  (as now)  → APKs
        └── Windows job            → setup.exe
                    both pass
                        └── one GitHub release, checksums in the notes
```

The Windows job:
1. Builds the Rust core (`serene_api.dll`), then the Flutter app with the sync keys compiled in.
2. Checks that `serene_api.dll`, `libmpv` and the Visual C++ files are in the folder.
3. Packs it with Inno Setup (free).
4. Installs it silently on the GitHub machine, starts it, and fails the build if it doesn't reach the home screen.

- **If either job fails, nothing is published**, so phone and PC never get different versions.
- **Secrets:** the job needs `SUPABASE_URL` and `SUPABASE_ANON_KEY`, which the Android release already uses. No signing key.
- **Without a certificate**, people see "Windows protected your PC" and choose More info, then Run anyway. The README will show this. PCs with **Smart App Control** on can block it completely, with no "run anyway" button.
- **Update safety:** with no signature, the SHA-256 check is what catches a broken or swapped download, so an update without a matching checksum is refused.
- **Older phone versions** must keep picking the APK when a release also holds an `.exe`. The code suggests they will; a test must prove it before the first joint release.
- A Windows build also runs on every pull request, so breakage shows before release day.

## Steps

Each step ends with something you can run or see.

| # | Step | Done when |
|---|---|---|
| 1 | **It starts.** `app/windows/` project, core DLL, start-up fixes, test build on GitHub | A build you download from GitHub opens on your PC and plays a song, in the phone layout |
| 2 | **Shared code.** Move data and state out of `ui/mobile` to a shared folder, with no change to the phone | All phone tests still pass |
| 3 | **Design.** Mockups of Home, playlist, search, Now Playing and settings, checked with the unslop rules | You approve them |
| 4 | **Main screens.** Sidebar, player bar, Home, search, library, album, artist, playlist, queue, lyrics, Now Playing | You can use it for a day without the phone |
| 5 | **PC features.** Media keys, right-click, drag, shortcuts, tray, equaliser, `serene://` sign-in, locked keys | Media keys work with the window hidden |
| 6 | **The rest.** Settings, sources, imports, downloads, stats, AI, phone and PC controlling each other | Every feature on the phone is on the PC or listed as left out |
| 7 | **Judge it.** Unslop review, keyboard and screen reader pass, speed | 21/24, no critical findings |
| 8 | **Release.** Setup file, self-update, workflow switched on, README download button | A beta installs, then updates itself to the next beta |

Step 1 comes first because it answers the risky questions (sound, core, media keys) before any design work. Steps 2 and 3 can run together.

**Left for later:** Discord presence, a portable zip, Windows on ARM, the Microsoft Store.

## Risks

- **Moving shared code (step 2)** touches the most phone files. It gets its own pull request, with nothing else in it.
- **1.1.2 work on the phone** would clash with step 2. Finish one before starting the other.
- **The Windows sound library** in `media_kit` is from September 2023. Step 1 tests it with real YouTube, FLAC and local files.
- **Only you have a Windows PC.** GitHub can prove that it installs and starts; only you can say how it sounds and feels.

## Decisions for you

1. **Version:** Windows arrives as a 1.2.0 beta after 1.1.2. *(Recommended, so the two don't clash.)*
2. **Closing the window:** quits, with tray as a setting. *(Recommended.)*
3. **Discord presence:** after the first release. *(Recommended.)*

When you say go, `CLAUDE.md` also needs its "Android phone only for now" rule changed.

## Checked so far

- Read the start-up, player, update and release code on the current branch.
- Looked up Windows support for each package on pub.dev. Without Windows support: `audio_service` and `audio_session` (they need the care above), and `home_widget` and `quick_actions` (not needed).
- Compiled the whole Rust core into a Windows DLL with no code changes (a test build made on Linux with the GNU tools; the release will use Microsoft's). It has not been run on Windows yet.
- Not checked: the Flutter app has not been built or run on Windows.
