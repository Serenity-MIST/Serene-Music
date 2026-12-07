# Serene Music: build plan

How to build Serene Music, from the core engine to the apps. The features are in `FEATURES.md`. The look and feel is designed separately, so this plan only sets up where the UI goes and what each screen needs.

## The approach

- **Rust core:** everything that's the same on every device. Sources, catalog, library, sync, stats, downloads and queue rules.
- **Flutter app:** shows things and plays audio. One shared layer, with a separate UI for the phone and the PC on top of it.
- **Sources and metadata providers are JavaScript plugins**, run inside the Rust core.
- **Build order:** the core comes first and is tested with a command-line tool before any screens exist. Then come the shared Flutter layer, then the phone and PC UIs.

## Stack

| Part | Pick | Why |
|---|---|---|
| Core language | Rust | Fast, low memory, one engine for every device |
| UI | Flutter | Large widget set, one language for phone and PC screens |
| Rust ↔ Flutter | `flutter_rust_bridge` v2 | Generates the Dart side; Rust can stream events to the UI |
| Plugin runtime | `rquickjs` (QuickJS) | Small sandboxed JavaScript engine inside Rust |
| Network | `reqwest` + `tokio` | Plugins call the host's `fetch`, and the core controls it |
| Local database | `rusqlite` (SQLite + FTS5) | Works offline, fast library search |
| Sync | Supabase (free plan) | Postgres, login, live updates, storage for covers |
| Encryption | `age` or `chacha20poly1305` | Encrypts API keys with your passphrase before upload |
| Playback | `media_kit` (libmpv) | Plays nearly any stream on Windows and Android |
| Media controls | `audio_service` (Android), `smtc_windows` (Windows) | Lock screen, notification, headset, media keys |
| App state | Riverpod | One state the phone and PC UIs both read |
| Discord | `discord-rich-presence` crate | Presence on PC |
| Android build | `cargo-ndk` | Builds the Rust core for each Android CPU type |
| CI and releases | GitHub Actions | Builds the Windows installer and APK on each tag |

## Project layout

```
Serene/
  core/                    Rust workspace
    crates/
      plugin-host/         QuickJS sandbox, host fetch, time limits
      sources/             repos, install, update, source health
      catalog/             metadata providers, merging, ISRC matching, your edits
      matcher/             song to best stream, per-song source picks
      library/             SQLite schema, migrations, search
      queue/               shuffle, repeat, history, continue where you left off
      downloads/           manual and smart downloads, per-device rules
      stats/               play events, totals, tops, streaks, heatmap, recap
      mixes/               daily mixes, Top Songs, On Repeat, release radar, smart radio
      lyrics/              LRCLIB and other lyric providers, LRC parsing
      sync/                Supabase, live updates, offline queue, snapshots, restore
      secrets/             passphrase encryption for API keys
      presence/            Discord presence
      api/                 everything Flutter calls
    cli/                   test the core with no UI
  plugin-sdk/              plugin types, docs, example source and provider
  app/                     Flutter
    lib/core/              bridge, Riverpod state, player, media controls
    lib/design/            colours, type, shared widgets (filled in by the design work)
    lib/ui/mobile/
    lib/ui/desktop/
  supabase/                SQL for tables and security rules
  .github/workflows/       Windows and Android builds, releases
  FEATURES.md
  PLAN.md
```

## Plugins

There are two kinds of plugins:

- **Source plugins** return streams: search, album, artist, playlist, related songs, and the stream URL for a song.
- **Metadata providers** return song info only: names, covers, credits, ISRC, genres, similar artists, lyrics.

A plugin can be both.

**Plugin files**
- `manifest.json`: id, name, version, kind (source, metadata or both), what it provides, allowed domains, and settings such as an API key field.
- `plugin.js`: functions the core calls:
  - `search`
  - `getAlbum`, `getArtist`, `getPlaylist`
  - `related`
  - `resolveStream`, which returns url, format, bitrate and expiry
  - `getLyrics`
  - `newReleases`
- **A repo** is a `repo.json` listing plugins with their version and file hash.

**Rules the core enforces**
- No file or system access. Network only through `host.fetch`, and only to the domains in the manifest.
- A time limit on every call, so one slow source never freezes the app.
- Hash checks before installing or updating.
- Expiring stream links are refreshed before they run out.
- Source health: each source's success rate and speed is tracked. A source that fails falls back to the next one.

**Built-in providers.** These are shipped as plugins, so they update like any other:
- MusicBrainz
- Deezer
- iTunes
- LRCLIB
- Last.fm (with your key)
- ListenBrainz
- Spotify (optional, with your key)
- YouTube Music metadata

The app ships with **no audio sources**. You add those repos yourself.

## Combined catalog

- Every song, album and artist gets one Serene ID.
- Provider results are linked to it by ISRC, then MusicBrainz ID, then title, artist and length.
- Each field takes the best value by your provider priority: covers, names, release date, credits.
- Your own edits are stored as overrides and always win.
- The UI never shows which provider a detail came from.

## Local database (on each device)

Main tables:
- `tracks`, `albums`, `artists`, plus provider link tables
- `overrides`: your metadata edits
- `stream_picks`: the source you chose for each song
- `likes`, `saved_albums`, `followed_artists`, `hidden`
- `playlists`, `playlist_items`, `folders`
- `play_events`: song, device, start time, seconds played, private flag
- `repos`, `plugins`, `plugin_settings`
- `settings`, plus `device_settings` (never synced)
- `downloads`, `download_rules` (never synced)
- `sync_outbox`: changes waiting to upload

Migrations are numbered from the first version so upgrades never lose data.

## Sync design (Supabase)

- Every synced change is written locally first, then added to `sync_outbox`.
- While online, the outbox uploads right away. Supabase live updates push changes from the other device within seconds.
- When the app opens, it pulls anything newer than its last sync.
- **Merging:**
  - Likes, playlists, settings and edits merge per item. The last change wins, using a timestamp plus the device ID.
  - Play events are only ever added, so they never conflict.
  - Deletes are kept as markers, so a deleted playlist doesn't come back from the other device.
- Row Level Security: only your signed-in account can read or write your rows.
- API keys are encrypted on the device with your passphrase. Supabase only stores scrambled data.
- A weekly snapshot goes to Supabase Storage, plus export to a file anytime. You can roll back to either.
- **Never synced:** downloads, download rules, local folders, cache, storage location, Discord on/off, alarms.
- Your project URL and key are entered in settings or by QR code, and never written into the repo.

## Build steps

### Side A: the core

**A1. Setup**
- Install Rust, Flutter, the Android NDK and `cargo-ndk`.
- Create the repo, the workspace and the Flutter app.
- Call one Rust function from Flutter.
- *Done when:* the same Rust text shows in the Windows app and on the phone.

**A2. Plugin host**
- QuickJS sandbox, `host.fetch` with domain rules, time limits, and turning results into Rust types.
- *Done when:* `cli search "song"` prints results from a test plugin.

**A3. Repos and source health**
- Add a repo by URL. Install, update and remove plugins, with hash checks.
- Track each source's health and fall back to the next one.
- *Done when:* the CLI installs from a repo URL and updates when the version changes.

**A4. Library database**
- All tables, migrations, and full-text search.
- *Done when:* the CLI can like a song, make a playlist and folder, and search the library offline.

**A5. Combined catalog**
- Metadata provider plugins, ISRC and MusicBrainz matching, field merging, provider priority, overrides.
- *Done when:* searching a song returns one merged entry with the best cover and credits, and an edit overrides it.

**A6. Matcher and streams**
- Score stream candidates, remember picks, switch source per song, refresh expiring links.
- *Done when:* `cli play-url <song>` returns a link that plays in a normal media player.

**A7. Queue and where you left off**
- Shuffle without repeats, repeat one or all, play next, history, and saving position and queue.
- *Done when:* the CLI restores the same queue and position after a restart.

**A8. Stats and mixes**
- Play events, totals with auto-scaling time, a per-device split, tops, streaks, heatmap and yearly recap.
- Daily mixes, Top Songs, On Repeat, release radar and smart radio, improved by your API keys when added.
- *Done when:* the CLI prints a stats summary and builds a daily mix from test history.

**A9. Lyrics**
- LRCLIB plus provider lyrics, LRC parsing with timestamps.
- *Done when:* the CLI prints synced lines for a song.

**A10. Downloads**
- Manual and smart downloads, per-device rules:
  - Wi-Fi or mobile data
  - monthly data cap
  - what counts and how far back is "recent"
  - storage limit
  - only while charging
- Resume, tags and covers, removing the oldest auto-downloads first.
- *Done when:* the CLI keeps a test "recent" set downloaded within a storage limit.

**A11. Sync and restore**
- Supabase tables and security rules, the outbox, live updates, merging, encrypted keys, snapshots, export and restore.
- *Done when:* two CLI instances on different machines see each other's likes within seconds, and "restore everything" rebuilds a fresh install.

**A12. Local files and Discord**
- Scan local folders into the library. Discord presence for the PC.
- *Done when:* local songs play from the CLI and Discord shows what's playing.

### Side B: the app

**B1. Shared Flutter layer**
- Bridge bindings and Riverpod state wrapping the core.
- The `media_kit` player with gapless preloading, background play and media controls on both systems.
- Audio settings: quality per network, data saver, normalisation, mono and balance.
- Sleep timer with fade, and the alarm on Android.
- Empty `lib/design/` ready for the look.
- *Done when:* a bare test screen plays a queue on both devices, controlled from the lock screen and the Windows media keys.

**B2. Phone UI**
- Screens:
  - Home (made for you), search, library, album/artist/playlist pages
  - Now playing with lyrics, queue, calm mode, car mode
  - Stats, sources, downloads, settings, sync and restore
- Touch first.
- *Done when:* everything in `FEATURES.md` for version 1 can be done on the phone.

**B3. PC UI**
- The same screens laid out for a wide resizable window: sidebar, panels, right-click menus, drag and drop, keyboard shortcuts.
- *Done when:* everything works by mouse and keyboard, and the window resizes cleanly.

B2 and B3 can be built at the same time.

**B4. Sharing, import and the rest**
- Share links and image cards, playlist import with a not-found report, private session, hiding songs and artists.
- *Done when:* a playlist from another app imports and the report lists anything missing.

**B5. Release and updates**
- Crash log on the device only: a rotating log file you can open from settings. Nothing is sent anywhere.
- Windows installer, signed APK.
- GitHub Actions builds both on each tag, and the app checks GitHub releases for updates.
- *Done when:* pushing a tag produces the installer and APK, and the installed app offers the update.

## Testing

- The CLI covers every core feature before the UI exists.
- Rust unit tests for merging, matching, sync merging and stats.
- Tests run on GitHub Actions, not on the PC.
- One end-to-end check per step on the real phone and PC.

## Later

- Own Rust audio engine: equaliser, crossfade, Automix
- Phone as a remote for the PC app
- Android Auto

## Still open

- The look and feel, designed separately. It fills `lib/design/` and shapes B2 and B3.
