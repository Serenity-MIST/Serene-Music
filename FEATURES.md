# Serene Music: feature list

The features agreed so far, before the full build plan.

## The app

- **Name:** Serene Music
- **For:** personal use only. No ads, no accounts with anyone but you, never published to any store.
- **Platforms:** Windows and Android phone. Android Auto comes later. No TV app.
- **Code:** public GitHub repo. Updates come from its releases.
- **Built with:** a Rust core (engine) and Flutter (UI), with a separate UI for phone and PC on the same core.

## Playback

- Gapless playback, with the next song loaded ahead
- Queue: play next, add to queue, reorder, shuffle, repeat one or all
- Background play
- Media controls: lock screen, notification, headset buttons, Windows media keys and overlay
- Continue where you left off, on any device (song, position and queue)
- Sleep timer that fades out instead of cutting off
- Alarm: wake up to a song (Android)

## Audio settings

- Streaming quality set separately for Wi-Fi and mobile data
- Download quality set separately from streaming quality
- Data saver mode
- Volume normalisation, so loud and quiet songs play at the same level
- Mono audio and left/right balance

## Search and catalog

- One search across all sources at once, grouped by songs, albums, artists and playlists
- Album, artist and playlist pages with play, shuffle and save
- **One combined catalog:** metadata from several providers merged into one clean catalog. You never see which provider each detail came from.
  - Providers: MusicBrainz (the backbone), Deezer, iTunes, YouTube Music, Spotify (optional), Last.fm, LRCLIB
  - Songs matched by ISRC and MusicBrainz ID, then by title, artist and length
  - Duplicates collapse into one entry, and each field takes the best value
  - You choose which provider wins for covers, names and so on
  - Edit any song, album or artist yourself, and your edit always wins
- Song credits (writers, producers) when a provider has them

## Library and playlists

- Liked songs, saved albums, followed artists, recently played
- Playlists with editable covers and descriptions
- Playlist folders
- Pin and sort the library: recent, A–Z, by creator
- Hide a song, or don't play an artist
- Import playlists from other apps, matched song by song, with a report of anything not found

## Made for you (built on the device, no server)

- Daily mixes grouped by the styles you listen to
- Your Top Songs and On Repeat playlists
- Release radar: new releases from artists you follow
- Smart radio: an endless queue from what you're playing, using sources' "related" lists and your own history
- **Better picks with your own API keys (optional):** add free keys in settings to improve mixes, radio and release radar. Keys are encrypted before they sync.
  - Last.fm: similar artists, similar songs, genre tags
  - ListenBrainz: open recommendations from your listening, no key needed for public data
  - Spotify: optional, only what its API still allows
  - Without keys, everything still works from your own history and the sources' "related" lists

## Lyrics

- Synced lyrics that scroll with the song
- Tap a line to jump there

## Downloads and offline

- Download songs, albums and playlists
- Offline mode
- **Downloads belong to each device.** What's offline on the phone doesn't affect the PC, and the other way round.
- **Smart downloads** keep recently played playlists and albums downloaded automatically. Settings per device:
  - Download over Wi-Fi only, or Wi-Fi and mobile data
  - Monthly mobile data cap, after which downloads wait for Wi-Fi
  - What counts: recent playlists and albums, liked songs, daily mixes (each can be turned on or off)
  - How far back counts as "recent": 7, 14 or 30 days
  - Storage limit. The oldest auto-downloads are removed first, and your own downloads are never touched.
  - Only while charging (phone)
- Downloading by hand follows the same Wi-Fi / mobile data choice, and asks first if it's set to Wi-Fi only

## Local files

- Play music already on the PC or phone, so Serene works even with no sources added

## Sources and plugins

- Sources are plugins, added from repo URLs as in Zangetsu
- Install, update and remove plugins from a Sources page
- The app ships with no sources
- **Switch source per song:** if a match sounds wrong, pick another version and Serene remembers it
- **Source health:** shows which sources are working, slow or down, and falls back to another one automatically

## Sync and restore (Supabase, free plan)

- **Live sync while online:** every change goes up as it happens and shows on the other device within seconds
- Catches up on anything missed when the app opens. Changes made offline wait and go up when you're back online.
- **What syncs:**
  - Liked songs, saved albums, followed artists, hidden songs and artists
  - Playlists, folders, order, pins, covers and descriptions
  - Listening history (all play events)
  - Source repos, installed plugins and their versions, plugin settings, provider priority
  - Metadata edits and per-song source choices
  - Settings
  - Where you left off
- **What stays on each device:**
  - Downloaded files and the offline list
  - Smart download rules
  - Local music folders, storage location and cache size
  - Discord presence (PC) and alarms (phone)
- Plugin API keys are encrypted on the device with a passphrase before upload
- Weekly backup snapshot, plus export a backup file anytime, to roll back if a sync goes wrong
- **One-tap restore on a new device:**
  1. Sign in.
  2. Tap "Restore everything". Sources, settings, library, playlists, stats and where you left off come back.
- **Users never see Supabase.** The project URL and public anon key are built into the app from `.env` at build time, never committed to the public code. Row Level Security keeps each account's data private. People only see Sign in, Create account, Forgot password and email-link sign-in. (Changed 7 Dec 2026; before, the user typed their own project URL and key.)

## Listening stats

- Total listening time combined, with a split per device under it (phone, PC)
- Time scales automatically: 45 min, 3 h 20 min, 2 d 4 h, 18 d 6 h. Tap to see exact minutes.
- Today, this week, month and year
- Top songs, artists, albums and genres for any period
- Listening streaks
- Heatmap of when you listen (hour by day)
- Yearly recap

## Car

- Car mode in the app: big buttons, simple screen

## Sharing and privacy

- Share a song as a link or an image card
- Private session: listen without it counting toward history, stats or mixes
- No ads, no tracking, no crash reporting services. A crash log is saved on the device only, and you can open it from settings.

## Signature features

- **Calm mode:** now playing turns into a slow full-screen colour wash from the cover art, with lyrics drifting on top
- Switch source per song
- Source health
- Import playlists

## Desktop extras

- Discord presence

## Later (after version 1)

- Equaliser and crossfade (own audio engine in Rust)
- Automix: smooth DJ-style transitions between songs, matching tempo and fading at the right moment. Needs the same Rust audio engine.
- Phone as a remote for the PC app
- Android Auto: browse recent, playlists, liked songs, downloads and daily mixes, plus search and controls. Needs "Unknown sources" turned on once in Android Auto's developer settings.

## Left out

- TV app
- Music videos, and Canvas-style looping videos
- Smart shuffle
- Anything that needs a shared server with other people: collaborative playlists, group sessions, friend activity, profiles
- Spotify-only content: Discover Weekly-level recommendations, AI DJ, podcasts, audiobooks, concerts

## Still to decide

- Look and feel of the UI (designed separately)
