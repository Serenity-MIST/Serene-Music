<div align="center">

<img src="docs/readme/banner.webp" width="860" alt="Serene Music: the Serene flower blooms open beside the name">

<br>

[![Latest release](https://img.shields.io/github/v/release/Serenity-MIST/Serene-Music?style=flat-square&label=release&color=F2A93B&labelColor=0E1116)](https://github.com/Serenity-MIST/Serene-Music/releases/latest)
[![Android 7+](https://img.shields.io/badge/Android-7%2B-1F5F63?style=flat-square&logo=android&logoColor=white&labelColor=0E1116)](https://github.com/Serenity-MIST/Serene-Music/releases/latest)
[![CI](https://img.shields.io/github/actions/workflow/status/Serenity-MIST/Serene-Music/ci.yml?branch=main&style=flat-square&label=checks&labelColor=0E1116)](https://github.com/Serenity-MIST/Serene-Music/actions/workflows/ci.yml)
[![MIT licence](https://img.shields.io/badge/licence-MIT-6B7A80?style=flat-square&labelColor=0E1116)](LICENSE)

### No ads. No tracking. No feed. Just your music.

<br>

<a href="https://github.com/Serenity-MIST/Serene-Music/releases/latest">
  <img src="https://img.shields.io/badge/Download%20for%20Android-F2A93B?style=for-the-badge&logo=android&logoColor=0E1116" height="44" alt="Download for Android">
</a>

<sub>Pick the <b>arm64</b> file for most phones. After that, Serene updates itself.</sub>

</div>

<br>

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="docs/readme/screens/home.png" width="250" alt="Home"><br><b>Home</b><br><sub>Mixes made on your phone, from what you play</sub></td>
    <td align="center" width="33%"><img src="docs/readme/screens/now-playing.png" width="250" alt="Now Playing"><br><b>Now Playing</b><br><sub>The screen takes its colour from the song</sub></td>
    <td align="center" width="33%"><img src="docs/readme/screens/lyrics.png" width="250" alt="Lyrics"><br><b>Lyrics</b><br><sub>Lit up word by word. Tap a line to jump</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/readme/screens/calm.png" width="250" alt="Calm mode"><br><b>Calm</b><br><sub>A slow colour wash, lyrics drifting on top</sub></td>
    <td align="center"><img src="docs/readme/screens/search.png" width="250" alt="Search"><br><b>Search</b><br><sub>Your songs first, the rest as it arrives</sub></td>
    <td align="center"><img src="docs/readme/screens/offline.png" width="250" alt="Offline"><br><b>Offline</b><br><sub>No mode to switch. What's downloaded just plays</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/readme/screens/profile.png" width="250" alt="Stats"><br><b>Stats</b><br><sub>When you listen, and for how long</sub></td>
    <td align="center"><img src="docs/readme/screens/recap.png" width="250" alt="Recap"><br><b>Recap</b><br><sub>Your year in music, as a card to share</sub></td>
    <td align="center"><img src="docs/readme/screens/sources.png" width="250" alt="Music sources"><br><b>Your sources</b><br><sub>Serene ships with none. You choose</sub></td>
  </tr>
</table>

<br>

## Why Serene

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>🌙 Calm by design</h3>
      Round covers, quiet colours and big, easy controls. Amber marks the one thing that matters on each screen. Nothing flashes, nothing nags.
    </td>
    <td width="50%" valign="top">
      <h3>🔒 Yours alone</h3>
      Your likes, playlists and history live on your phone and in your own private account. No ads, no trackers, no one else can read them.
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>🧩 You pick the sources</h3>
      Serene plays from plugins you add yourself, from any repo link. It ships with no audio source of its own.
    </td>
    <td valign="top">
      <h3>📶 Offline without thinking</h3>
      Downloaded songs carry a small amber arrow. When the signal drops, they keep playing and everything else waits.
    </td>
  </tr>
</table>

## What it does

| | |
|---|---|
| 🎧 **Listen** | Gapless playback, synced lyrics, a queue you can drag and swipe, bookmarks in long tracks, a sleep timer and Car mode |
| 🌊 **Calm** | Now Playing becomes a slow colour wash taken from the cover, with the lyrics drifting on top |
| ✨ **Made for you** | Daily mixes built on your phone from what you play, like and skip. No server and no AI key needed |
| 📚 **Library** | Playlists, smart playlists, liked songs, albums, artists and local files, with star ratings and hidden songs |
| 📥 **Import** | Paste a playlist link from another app. Serene matches it song by song and tells you what it couldn't find |
| 🔄 **Sync** | Sign in and your library follows you to every phone, live. A new phone is ready in seconds |
| 📊 **Stats** | Listening time, a map of when you listen, and a yearly Recap |
| ⬆️ **Updates** | Serene checks for new versions itself and installs them with one tap |

## Privacy

- No ads, no analytics, no trackers.
- Your account is only for sync, and each person's data is locked so only they can read it.
- Music sources you add stay on your phone. Sync only keeps the links to them, never the files.

<br>

<details>
<summary><b>For developers</b>: how it's built, building it yourself, plugins</summary>

<br>

### How it's built

```mermaid
flowchart TB
    app["<b>Flutter app</b><br>phone screens and design system"]
    core["<b>Rust core</b><br>catalog · library · queue · sync<br>downloads · stats · mixes · lyrics"]
    plugins["<b>Plugins</b> (JavaScript, sandboxed)<br>source · metadata · importer"]
    app <--> core
    core <--> plugins
```

The Rust core does the work and Flutter draws the screens. Plugins run in a sandbox inside the core.

### Plugins

A plugin can be any mix of three kinds:

- **source**: finds songs and returns something to play
- **metadata**: names, covers, artist photos and lyrics
- **importer**: reads a playlist from another app

Song-info plugins come built in. Audio sources do not: add your own in **Settings › Music sources › Add repo** by pasting a repo link. Writing a plugin is covered in [plugin-sdk/README.md](plugin-sdk/README.md).

### Build it yourself

You'll need Flutter, JDK 17, and Rust with the Android targets and `cargo-ndk`.

```sh
# 1. build the Rust core for Android
cd core
cargo ndk -t arm64-v8a -t armeabi-v7a -t x86_64 -o ../app/android/app/src/main/jniLibs build -p serene-api --release

# 2. build and install the app
cd ../app
flutter build apk --debug
flutter install
```

For sync, create a free Supabase project, run the SQL in [`supabase/migrations`](supabase/migrations), and put its URL and anon key in a `.env` file at the repo root before building. The `.env` file is never committed.

Releases are built and signed by GitHub when a version tag is pushed. See [plans/release-signing-setup.md](plans/release-signing-setup.md).

### Repo layout

| Folder | What's in it |
|---|---|
| [`app/`](app) | Flutter app: shared code, the design system, the phone screens |
| [`core/`](core) | Rust workspace, one crate per area, plus a test CLI |
| [`plugin-sdk/`](plugin-sdk) | The plugin contract, types, docs and built-in plugins |
| [`supabase/`](supabase) | Tables and row-level security for sync |
| [`design/`](design) | Mockups, tokens and concept videos |

</details>

<br>

<div align="center">

**Status:** early and personal. Android first; a PC version may follow later.

<sub>Made for listening, not for scrolling. · [MIT licence](LICENSE)</sub>

</div>
