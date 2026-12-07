<div align="center">

<img src="docs/readme/logo.svg" width="96" alt="Serene logo">

# Serene Music

**A calm, private music player for Android.**<br>
No ads. No tracking. No feed. Just your music.

<br>

<img src="docs/readme/home.png" width="860" alt="Home online, Home offline and a playlist">

</div>

<br>

## Why Serene

- **Round, quiet design.** Covers are circles, the screen takes its colour from the song that's playing, and amber marks the one thing that matters.
- **Yours alone.** Your likes, playlists and history live on your phone and in your own private account, which only you can read.
- **Bring your own sources.** Serene ships with no audio source. You add the ones you trust as plugins, from any repo link.
- **Works offline, without a mode switch.** Downloaded songs carry a small amber arrow. With no signal, everything else greys out and is skipped.

<div align="center">
<br>
<img src="docs/readme/search.png" width="860" alt="Playlist offline, Search online and Search offline">
<br><br>
</div>

## What it does

| | |
|---|---|
| **Listen** | Gapless playback, synced lyrics you can tap to jump, a queue you can drag and swipe, a sleep timer, Car mode |
| **Calm mode** | Now Playing becomes a slow colour wash from the cover, with the lyrics drifting on top |
| **Made for you** | Daily mixes built on the phone from what you play, like and skip. No server, no AI key needed |
| **Library** | Playlists, liked songs, albums, artists and local files in one place, with hidden songs and blocked artists |
| **Import** | Paste a Spotify or YouTube playlist link. Serene matches it song by song and tells you what it couldn't find |
| **Sync** | Sign in and your library syncs live between devices, with one-tap restore on a new phone |
| **Stats** | Listening time, a heatmap of when you listen, a per-device split, and a yearly Recap |
| **Share** | Send a song, album or playlist as links for other apps, or as an image card |

## How it's built

```
┌──────────────────────────────┐
│  Flutter app (phone UI)      │   app/
├──────────────────────────────┤
│  Rust core                   │   core/
│  catalog · library · queue   │
│  sync · downloads · stats    │
│  mixes · lyrics · matcher    │
├──────────────────────────────┤
│  Plugins (JavaScript)        │   plugin-sdk/
│  source · metadata · import  │
└──────────────────────────────┘
```

The Rust core does the work and Flutter draws the screens. Plugins run in a sandbox inside the core.

## Sources and plugins

A plugin can be any mix of three kinds:

- **source**: finds songs and returns something to play
- **metadata**: names, covers, artist photos, lyrics
- **importer**: reads a playlist from another app

Song-info plugins (Deezer, iTunes, MusicBrainz, LRCLIB) come built in. To add audio, open **Settings › Music sources › Add repo** and paste a repo link, for example:

```
https://raw.githubusercontent.com/Serenity-MIST/serene-plugins/main/repo.json
```

Writing your own plugin is covered in [plugin-sdk/README.md](plugin-sdk/README.md).

## Build it yourself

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

For sync, create a free Supabase project, run the SQL in [`supabase/migrations`](supabase/migrations), and put its URL and anon key in a `.env` file at the repo root before building. People using the app only ever see Sign in. The `.env` file is never committed.

## Repo layout

| Folder | What's in it |
|---|---|
| [`app/`](app) | Flutter app: shared code, the design system, the phone screens |
| [`core/`](core) | Rust workspace, one crate per area, plus a test CLI |
| [`plugin-sdk/`](plugin-sdk) | The plugin contract, types, docs and built-in plugins |
| [`supabase/`](supabase) | Tables and row-level security for sync |
| [`design/`](design) | Mockups, tokens and concept videos |

## Status

Early and personal. Android first; a PC version may follow later.

## License

[MIT](LICENSE)

<div align="center">
<br>
<sub>Made for listening, not for scrolling.</sub>
</div>
