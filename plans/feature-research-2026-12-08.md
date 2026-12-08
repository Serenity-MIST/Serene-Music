# Feature research (8 Dec 2026)

What other music apps do that Serene could learn from. Research only: nothing here is agreed or started. The user picks.

**How this was made:** web search and page reads covering big streaming apps, the best Android players for local files, Android's own media and haptics guidance, design write-ups and wish-list threads. Ideas Serene already has (see `FEATURES.md`, `plans/next-fixes.md`, `plans/fix-round-2.md`) were left out unless the other app does it in a clearly better way. Things in "Left out" in `FEATURES.md` (video, looping canvases, group sessions, friend activity) were skipped.

**Key** (every idea below has a number, 1-92, so the user can say yes or no to each one)
- **Size:** S = a day or less, M = a few days, L = a week or more.
- **Owner:** Design = Design system, Browse = Browse (home, search, library, extras), Playing = Playing, You = Settings and you, Core = Core and data. "A + B" means A leads.
- **★** = in the Top 25.
- Source links point to the page where the idea was found. Some are reviews or forum posts, not the app maker's own page, so a detail may have changed since.

---

## Top 25 (best value for effort, calm style)

| # | Idea | Area | Size | Owner |
|---|------|------|------|-------|
| 1 | Swipe a song row right to add to queue, left to like | Library | S | Browse |
| 2 | Swipe the mini player sideways to skip, up to open | Now Playing | S | Playing |
| 3 | Cover gently shrinks when paused, grows back on play | Now Playing | S | Playing + Design |
| 4 | Light haptic ticks on seek, sleep-timer dial and toggles | Motion | S | Design |
| 5 | Pins: a small row of up to 6 pinned favourites at the top of Home | Home | M | Browse + Core |
| 6 | "Stop after this song" and "stop after N songs" in the sleep timer | Queue | S | Playing |
| 7 | Live countdown on the sleep timer chip, tap to extend 5 min | Queue | S | Playing |
| 8 | Queue screen with shuffle, repeat and sleep timer buttons right there | Queue | S | Playing |
| 9 | Swipe left to remove from queue, with an "Undo" snackbar | Queue | S | Playing |
| 10 | When the queue ends, keep going with a calm radio from the last song (switchable) | Queue | M | Core + Playing |
| 11 | Snooze a song for 30 days (not hidden for ever) | Library | S | Core + Browse |
| 12 | Lyrics: past, current and next lines told apart by fade and soft blur | Lyrics | S | Playing |
| 13 | Lyrics saved with downloads so they work offline | Lyrics | S | Core |
| 14 | Pick lines and share them as a lyric card | Lyrics | M | Playing |
| 15 | "Resume when headphones or car Bluetooth connect" | Settings | M | Core + You |
| 16 | A play counts only after N seconds or N % of the song | Profile | S | Core + You |
| 17 | "On this day": songs you played around this date in past years | Home | M | Core + Browse |
| 18 | Search that forgives typos and also searches lyrics | Search | M | Core |
| 19 | Search inside a playlist, album or Liked Songs | Search | S | Browse |
| 20 | Fast scroll bar with letter bubble in long lists | Library | S | Design + Browse |
| 21 | Quick filter chips in Library (Downloaded, Local, Liked, by mood or genre) | Library | M | Browse + Core |
| 22 | Friendly empty states with one clear next step | Accessibility / all | S | Design + all screens |
| 23 | Home-screen widget that follows the cover colours, resizable | Widgets | M | Playing + Design |
| 24 | Respect the phone's "remove animations" setting everywhere, plus a Calm-safe still mode | Accessibility | S | Design |
| 25 | Tappable credits: tap a writer or producer to see their other songs | Now Playing | M | Core + Browse |

Why these: each one is small to medium, makes the app feel finished in daily use, and none adds noise to Serene's calm look. Most are gestures, timing and memory details rather than new screens.

---

## Home

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 1 | ★ **Pins:** you pin up to about 6 songs, albums, playlists or artists to a fixed row at the top of Home. | Apple Music, from iOS 26 ([What Hi-Fi?](https://www.whathifi.com/headphones/wireless-headphones/this-useful-apple-music-ios-26-update-is-the-feature-ive-been-waiting-for)) | M | Browse + Core |
| 2 | **Speed dial grid:** a grid of recent things where you can also pin items, each with a small pin mark. Could merge with the "Jump back in" grid from round 2. | YouTube Music ([Android Authority](https://www.androidauthority.com/youtube-music-speed-dial-3494820)) | M | Browse |
| 3 | ★ **On this day:** a quiet card with songs you played around this date in earlier years. | Namida, "Lost Memories" ([GitHub](https://github.com/namidaco/namida)) | M | Core + Browse |
| 4 | **Mood picker for mixes:** choose a feeling (calm, focus, energy, sad, party) and the endless mix leans that way. Fits Calm mode well. | Deezer, mood mixes ([TechRadar](https://techradar.com/news/deezer-one-ups-spotify-with-playlist-mixes-that-match-your-mood)) | L | Core + Browse |
| 5 | **Mix from one genre:** tap a genre chip on a mix to get a fresh 30-song mix of just that genre. | Spotify, 2025 ([Spotify newsroom](https://newsroom.spotify.com/2025-09-05/new-user-controls-personalize-listening/)) | M | Core + Browse |
| 6 | **Home shelves you can hide or reorder** (long-press a shelf title). | Common in custom players; Namida's many page options ([GitHub](https://github.com/namidaco/namida)) | M | Browse |
| 7 | **Starter card on a fresh install:** instead of an empty Home, one card explains the three ways to get music in (add a source, scan local files, import). | Material empty-state guidance ([Material](https://m2.material.io/design/communication/empty-states.html)) | S | Browse + Design |

## Search

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 8 | ★ **Typo-tolerant search** that also matches lyrics, file names and album names. | Namida ([GitHub](https://github.com/namidaco/namida)) | M | Core |
| 9 | ★ **Search inside a playlist, album or Liked Songs** (pull down to reveal a small field). Users miss this in some big apps. | Wish list for YouTube Music ([Android Central](https://www.androidcentral.com/youtube-music-wishlist)) | S | Browse |
| 10 | **Search by credit:** find songs by a writer or producer, not just the main artist. | Spotify wish list ([Android Authority](https://androidauthority.com/spotify-features-wishlist-3473975)) | M | Core |
| 11 | **Choose what a tapped search result plays:** just that song, the album, or the artist's songs. | Namida ([GitHub](https://github.com/namidaco/namida)) | S | Browse + You |
| 12 | **Recent searches** with a swipe or small x to remove each one, and a "Clear all". | Common pattern (Spotify, YouTube Music) | S | Browse |
| 13 | **Results by type as chips** (Songs, Albums, Artists, Playlists, Lyrics, Local) that stay put while typing. | Common pattern | S | Browse |
| 14 | **Hide result types you never use** so searches stay short. | Poweramp ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)) | S | You + Browse |

## Library

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 15 | ★ **Swipe a song row:** right adds to queue (with a small "Added" note), left likes it. | Spotify ([Android Central](https://www.androidcentral.com/apps-software/spotify-is-finally-adding-this-highly-requested-feature-to-its-android-app)); Namida swipe actions ([GitHub](https://github.com/namidaco/namida)) | S | Browse |
| 16 | ★ **Snooze a song for 30 days:** softer than hiding; it comes back on its own. | Spotify, 2025 ([Spotify newsroom](https://newsroom.spotify.com/2025-09-05/new-user-controls-personalize-listening/)) | S | Core + Browse |
| 17 | **Skip a song only in this playlist** (greyed, stays in the list, not played). | Spotify, 2025 ([Spotify newsroom](https://newsroom.spotify.com/2025-09-05/new-user-controls-personalize-listening/)) | S | Core + Browse |
| 18 | ★ **Quick filter chips** at the top of Library: Downloaded, Local, Liked, plus mood or genre. | Spotify "smart filters" ([Spotify newsroom](https://newsroom.spotify.com/2025-09-05/new-user-controls-personalize-listening/)) | M | Browse + Core |
| 19 | **Smart playlists from rules** (for example "liked, not played in 3 months", "added this year", "under 4 min"). | Symfonium ([symfonium.app](https://symfonium.app/)); Namida ([GitHub](https://github.com/namidaco/namida)) | L | Core + Browse |
| 20 | ★ **Fast scroll bar** with a letter or year bubble on long lists. | Asked for in the YouTube Music missing-features thread ([Google support](https://support.google.com/youtubemusic/thread/70225635/megathread-missing-features-things-that-needs-to-improve?hl=en)) | S | Design + Browse |
| 21 | **Sort albums by release date, newest first,** and by "most played". | Design write-up on the ideal music app ([hicks.design](https://hicks.design/journal/my-perfect-music-app-doesnt-exist)); Namida ([GitHub](https://github.com/namidaco/namida)) | S | Browse |
| 22 | **Select many songs across screens** into one tray, then add them all to a playlist or queue. | Namida, global selection ([GitHub](https://github.com/namidaco/namida)) | M | Browse |
| 23 | **Split "feat." artists** out of titles so featured artists get their own page. | Namida ([GitHub](https://github.com/namidaco/namida)) | M | Core |
| 24 | **Ignore short files** (voice notes, ringtones) when scanning local music, with a minimum length. | Poweramp ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)); Namida ([GitHub](https://github.com/namidaco/namida)) | S | Core + You |
| 25 | **Browse local music by folder**, as a tree or flat list. | Musicolet ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)) | M | Browse + Core |
| 26 | **Rate albums or songs** (simple 1–5 or a "favourite" mark beyond Like), usable in smart playlists. | Reddit wish list, reposted ([Spotify Community](https://community.spotify.com/t5/Live-Ideas/The-almost-Ultimate-feature-request-reddit/idc-p/7099061)) | M | Core + Browse |

## Now Playing

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 27 | ★ **Cover shrinks slightly when paused** and eases back on play, so the state shows without a new icon. | Apple Music, per design write-up ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)) | S | Playing + Design |
| 28 | ★ **Swipe the mini player** left or right to skip, up to open Now Playing. Same swipe on the big cover. | Poweramp ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)); Musicolet swipe up/down ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)) | S | Playing |
| 29 | **Gentle wavy seek bar** that waves while playing and goes flat when paused. Android's own media style. | Android 13+ media controls; Flutter package exists ([pub.dev](https://pub.dev/packages/m3e_seekbar)) | S | Design + Playing |
| 30 | **Waveform seek bar** drawn from the song's loudness (optional look). | Namida ([GitHub](https://github.com/namidaco/namida)); Poweramp ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)) | M | Core + Playing |
| 31 | ★ **Credits you can tap:** an "i" opens writers and producers, each one tappable. | Tidal ([SoundGuys](https://soundguys.com/tidal-hifi-rvw-25846)) | M | Core + Browse |
| 32 | **Output picker button:** shows where sound goes (phone, headphones, car) and opens the system switcher. | Android media controls ([Android Authority](https://www.androidauthority.com/android-16-media-output-switcher-3547363)) | S | Playing |
| 33 | **"Start radio from this song"** in the song menu. Serene has smart radio; this is a quick entry point if missing. | Tidal track radio ([What Hi-Fi?](https://www.whathifi.com/advice/25-tidal-tips-tricks-and-features)); Deezer ([Deezer help](https://support.deezer.com/hc/articles/115004367189)) | S | Playing |
| 34 | **Bookmarks in long tracks** (live sets, mixes): save a time and jump back. | Namida ([GitHub](https://github.com/namidaco/namida)) | M | Core + Playing |
| 35 | **Long-press cover for quick actions** (lyrics, credits, share, switch source). | Poweramp ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)); Namida artwork gestures ([GitHub](https://github.com/namidaco/namida)) | S | Playing |
| 36 | **Slow soft "breathing" edge glow** in cover colours on the mini player while playing (off by default). | Namida ([GitHub](https://github.com/namidaco/namida)) | S | Design + Playing |

## Lyrics

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 37 | ★ **Line states by fade and blur:** the current line clear, the next one soft, past lines faded. | Apple Music, per design write-up ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)) | S | Playing |
| 38 | **Word-by-word highlight** when the lyrics file has word timings. | Apple Music ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)); Namida word-synced lyrics ([GitHub](https://github.com/namidaco/namida)) | M | Core + Playing |
| 39 | ★ **Lyrics saved with downloads,** so they show offline. | Spotify ([Spotify newsroom](https://newsroom.spotify.com/tag/lyrics)) | S | Core |
| 40 | ★ **Pick lines to share** as a calm lyric card (the round 2 idea, with line picking). | Spotify ([Spotify help](https://support.spotify.com/article/lyrics)) | M | Playing |
| 41 | **Translation under each line**, and an optional sound-it-out line for other scripts. | Apple Music, iOS 26 ([MacRumors](https://www.macrumors.com/guide/ios-26-music/)) | L | Core + Playing |
| 42 | **Small lyric preview under the cover** on Now Playing, with a way to turn it off. | Spotify ([Spotify newsroom](https://newsroom.spotify.com/tag/lyrics)) | S | Playing |
| 43 | **Fix the timing yourself:** nudge lyrics earlier or later, and remember it per song. | Namida built-in sync editor ([GitHub](https://github.com/namidaco/namida)); Musicolet edits LRC ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)) | M | Playing + Core |
| 44 | **Read lyrics from local files** (embedded tags and `.lrc` next to the song). | Musicolet, Poweramp ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)) | S | Core |

## Queue

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 45 | ★ **Shuffle, repeat and sleep timer buttons inside the queue screen.** | Spotify, 2025 ([TechCrunch](https://techcrunch.com/2025/05/07/spotifys-latest-update-gives-users-more-control-over-their-listening-experience)) | S | Playing |
| 46 | ★ **Swipe left to remove from queue**, with Undo. | Spotify ([Android Authority](https://www.androidauthority.com/spotify-shortcuts-gestures-android-3644492/)) | S | Playing |
| 47 | ★ **Keep playing when the queue ends** with radio from the last song, and show those picks as a faint "Suggested" section below your queue. | Tidal ([What Hi-Fi?](https://www.whathifi.com/advice/25-tidal-tips-tricks-and-features)); Spotify ([TechCrunch](https://techcrunch.com/2025/05/07/spotifys-latest-update-gives-users-more-control-over-their-listening-experience)); Symfonium Smart Queue ([docs](https://docs.symfonium.app/wiki/other/smart-queue-and-smart-flow/)) | M | Core + Playing |
| 48 | ★ **Sleep timer by song count or "end of this song"**, not only minutes. | Musicolet ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)); Namida ([GitHub](https://github.com/namidaco/namida)) | S | Playing |
| 49 | ★ **Countdown shown on the timer chip;** tap to add 5 minutes or cancel. | YouTube Music ([SlashGear](https://www.slashgear.com/2252678/youtube-music-features-worth-trying-at-least-once/)) | S | Playing |
| 50 | **Several saved queues:** switch between them and each remembers its place. | Musicolet ([Tech Support Alert](https://www.techsupportalert.com/content/superb-music-player-multiple-queues-and-advanced-features-free-and-no-ads.htm)) | L | Core + Playing |
| 51 | **Add several songs "in order after the last one I added"** instead of each jumping to the top. | Namida ([GitHub](https://github.com/namidaco/namida)) | S | Core |
| 52 | **Repeat this song N times**, then move on. | Namida ([GitHub](https://github.com/namidaco/namida)) | S | Core + Playing |
| 53 | **Clear queue** and **save queue as playlist** buttons. | Wish list for YouTube Music ([Android Central](https://www.androidcentral.com/youtube-music-wishlist)) | S | Playing |

## Profile and stats

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 54 | ★ **When a play counts:** a setting for minimum seconds or percent, so skips don't fill stats. | Namida ([GitHub](https://github.com/namidaco/namida)) | S | Core + You |
| 55 | **Edit history:** remove single plays, or pause history (private session exists; this is the clean-up side). | YouTube Music ([Google help](https://support.google.com/youtubemusic/answer/6313542)); Namida ([GitHub](https://github.com/namidaco/namida)) | S | You + Core |
| 56 | **"Listening age" style fact in the recap:** which years of music you lean towards, from release dates. | Spotify Wrapped 2025 ([Spotify newsroom](https://newsroom.spotify.com/2025-12-03/how-your-wrapped-is-made/)) | S | Core + You |
| 57 | **Guess first, then reveal** in the recap (guess your top artist, then see). Playful but quiet. | Spotify Wrapped ([Spotify newsroom](https://newsroom.spotify.com/2025-12-03/how-your-wrapped-is-made/)) | M | You |
| 58 | **Number of genres explored** this year. | Spotify Wrapped ([Spotify newsroom](https://newsroom.spotify.com/2025-12-03/how-your-wrapped-is-made/)) | S | Core + You |
| 59 | **Most played for any date range** you choose (not just week, month, year). | Namida ([GitHub](https://github.com/namidaco/namida)) | S | You |
| 60 | **Top artists in a short "My activity" view** from Profile. | Tidal ([TechRadar](https://www.techradar.com/reviews/tidal)) | S | You |

## Settings

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 61 | ★ **Resume when headphones or car Bluetooth connect** (and pause when they disconnect, already standard). | Poweramp ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)) | M | Core + You |
| 62 | **Pause rules:** what happens on a call, a notification sound, or volume set to 0. | Namida ([GitHub](https://github.com/namidaco/namida)) | M | Core + You |
| 63 | **Skip silence** at the start and end of songs. | Namida ([GitHub](https://github.com/namidaco/namida)) | M | Core |
| 64 | **Short fade on play and pause** instead of a hard cut. | Namida ([GitHub](https://github.com/namidaco/namida)) | S | Core |
| 65 | **Volume and sound settings per output** (headphones vs car vs speaker). Waits on the later EQ. | Musicolet ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)) | L | Core + You |
| 66 | **Settings search** at the top of Settings. | Common pattern | S | You |
| 67 | **"Turn off autoplay and suggestions"** in one clear place. | Spotify ([TechCrunch](https://techcrunch.com/2025/05/07/spotifys-latest-update-gives-users-more-control-over-their-listening-experience)) | S | You |

## Import

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 68 | **Import listening history** from other apps' data exports (so stats start full). | Namida imports YouTube history ([GitHub](https://github.com/namidaco/namida)) | M | Core + Browse |
| 69 | **Import playlist files** (`.m3u`) from the phone, and watch a folder for new ones. | Namida ([GitHub](https://github.com/namidaco/namida)) | M | Core + Browse |
| 70 | **Back up and restore play counts** with playlists in the export file. | Musicolet ([APKMirror changelog](https://www.apkmirror.com/apk/krosbits/musicolet-music-player-free-no-ads/musicolet-music-player-free-no-ads-6-5-release/)) | S | Core |
| 71 | **Build a playlist from Liked Songs** (filter, then save as playlist). | Spotify, 2025 ([Spotify newsroom](https://newsroom.spotify.com/2025-09-05/new-user-controls-personalize-listening/)) | S | Browse |

## Notifications, widgets and lock screen

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 72 | **Like button in the notification** (as a custom action, not a copy of play or skip). | Android media guidance ([Android Developers](https://developer.android.com/media/implement/surfaces/mobile)) | S | Playing |
| 73 | ★ **Home-screen widget** that takes cover colours, resizable, with a small and a large size. | Symfonium ([symfonium.app](https://symfonium.app/)); Musicolet ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)) | M | Playing + Design |
| 74 | **Shortcut widget** that starts one playlist or mix, showing its cover. | Symfonium ([symfonium.app](https://symfonium.app/)) | S | Playing |
| 75 | **Pins widget** showing your pinned items on the home screen. | Apple Music, iOS 26 ([9to5Mac](https://9to5mac.com/2025/09/24/heres-everything-new-for-apple-music-in-ios-26/)) | M | Playing + Browse |
| 76 | **Quick settings tile** (play/pause, or start sleep timer). | Namida ([GitHub](https://github.com/namidaco/namida)) | S | Playing |
| 77 | **Large, sharp cover on the lock screen** (art sized for the system limit), with an option to blur it. | Poweramp ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)); Android art limit ([Android Developers](https://developer.android.com/media/implement/surfaces/mobile)) | S | Playing |
| 78 | **Long-press app icon shortcuts:** Search, Liked Songs, Resume, Calm mode. | Common Android pattern | S | Browse |
| 79 | **Quiet downloads notification:** one grouped line with progress, not one per song. | Complaint in YouTube Music thread ([Google support](https://support.google.com/youtubemusic/thread/70225635/megathread-missing-features-things-that-needs-to-improve?hl=en)) | S | Core + You |

## Motion and haptics

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 80 | ★ **Haptic ticks:** a light tick for each step on sliders and dials (sleep timer, seek steps) and on toggles, using Android's built-in types. | Android haptics guidance ([Android Developers](https://developer.android.com/reference/android/view/HapticFeedbackConstants)); principles ([Android Developers](https://developer.android.com/develop/ui/views/haptics/haptics-principles)) | S | Design |
| 81 | **Keep repeated ticks very light** or skip them when the steps are dense, so it feels like texture, not buzzing. | Android haptics guidance ([Android Developers](https://developer.android.com/reference/android/view/HapticFeedbackConstants)) | S | Design |
| 82 | **Like animation under half a second** at a steady 60 fps, with one small burst; no bounce on unlike. | Spotify design team ([Spotify Design](https://spotify.design/article/bringing-the-spotify-heart-to-life)) | S | Design |
| 83 | **Shared cover movement** between list, mini player and Now Playing (round 2 has the cover flight; extend it to album and playlist pages). | Common pattern; Apple Music | M | Design + Browse |
| 84 | **Press depth:** buttons sink a touch when pressed, so taps feel received. | Mini player case study ([Contra](https://contra.com/p/YQrs3P3k-music-player-pocket-nostalgia-modern-control-case-study)) | S | Design |
| 85 | **Skeleton rows that fade into real content** instead of spinners on Home, Search and pages. | Common pattern | S | Design |

## Accessibility

| No. | Idea | Who does it | Size | Owner |
|----|------|-------------|------|-------|
| 86 | ★ **Follow the phone's "remove animations" setting:** turn off the cover flight, Calm blobs and petals, keep a still colour wash. | Spotify points users to reduce-motion settings ([Spotify Community](https://community.spotify.com/t5/FAQs/Update-your-Accessibility-settings/ta-p/5497737)) | S | Design |
| 87 | **Screen reader check of every screen:** each button has a spoken name, and fields like "search in playlist" can be reached. A big app was criticised for exactly that field. | ([Spotify Community](https://community.spotify.com/t5/Android/Accessibility-Bug-search-in-playlist-on-Android/td-p/7388042)) | M | Design + all screens |
| 88 | **Hide decorative art from the screen reader** so it doesn't read "image" over and over. | Material empty-state guidance ([Material](https://m2.material.io/design/communication/empty-states.html)) | S | Design |
| 89 | ★ **Friendly empty states:** a soft line of text and one clear button (for example "No downloads yet. Find something to keep."). | Material ([Material](https://m2.material.io/design/communication/empty-states.html)) | S | Design + all screens |
| 90 | **Bigger text holds up:** check every screen at the phone's largest font size; nothing cut off. | Spotify relies on system font size ([Spotify help](https://support.spotify.com/ag/article/accessibility/)) | S | Design |
| 91 | **Controls in reach of one thumb:** main actions in the bottom third of the screen. | Musicolet ([Make Tech Easier](https://maketecheasier.com/musicolet-android-music-player)) | S | Design |
| 92 | **Mono audio and balance** are in Serene already; add a **high-contrast option** for lyrics over Calm's moving colours. | New idea from the research | S | Playing + Design |

---

## Notes for the user

- **Smart shuffle** is in `FEATURES.md` "Left out" but was listed as a round 2 idea. The "keep playing when the queue ends" idea above is a gentler version that only adds after your queue, never inside it.
- **Mood picker** and **translation** are the two biggest ideas. Translation would need a free translation source; none was checked.
- Ideas about friends, group listening and looping video were found but skipped, because `FEATURES.md` leaves them out.
- Some sources are reviews or forum threads, not the app maker's own page. A few details (exact limits such as "6 pins") may have changed.

---

## UI and animation details (second pass)

Second research pass, 8 Dec 2026, on how the best music apps look and feel moment to moment. Ideas 1–92 and the round 2 decisions (centred dialogs, big controls, Lucide icons, softer dark ground, cover-tinted Home, featured mix card, "Jump back in" grid, cover flight, reactive glow, skeleton loaders) are not repeated. Where a detail refines one of them, it says so.

**Timing words used below:** "ease-out" means fast start, gentle stop (for things arriving). "ease-in" means gentle start, fast finish (for things leaving). "Standard" means a smooth start and stop (for things moving on screen). "Spring" means the movement follows the finger's speed and settles on its own instead of running for a fixed time. Material's own values: enter `Cubic(0.05, 0.7, 0.1, 1.0)`, leave `Cubic(0.3, 0, 0.8, 0.15)`, standard `Cubic(0.2, 0, 0, 1)`.

### Transitions

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 93 | **Three named curves for the whole app:** enter (ease-out), leave (ease-in), move (standard), mapped onto DESIGN.md's `expo.out`, `power3.in` and `power2.inOut`, so every screen uses the same feel. | Material easing tokens in Flutter ([Flutter API](https://api.flutter.dev/flutter/material/Easing-class.html)) | S | Design |
| 94 | **A short duration scale:** 100 ms small fades, 200 ms icons and toggles, 300 ms page swaps, 400–500 ms big moves; nothing over 600 ms except the cover flight and Calm. | Material duration tokens, 50–1000 ms in 16 steps ([Flutter API](https://api.flutter.dev/flutter/material/Durations-class.html)) | S | Design |
| 95 | **Leaving is quicker than arriving:** exits take about two thirds of the entry time (enter 300 ms, leave 200 ms), so the next thing is never kept waiting. | Material motion ([Material](https://m1.material.io/motion/duration-easing.html)) | S | Design |
| 96 | **Fade-through between the four main tabs:** old page fades out in the first third, new page fades in while growing from 92% to 100%, about 300 ms; no sideways slide, since tabs are siblings. | Material fade-through pattern ([Material](https://material.io/design/motion/the-motion-system.html)); Flutter codelab ([Google Codelabs](https://codelabs.developers.google.com/codelabs/material-motion-flutter)) | S | Browse |
| 97 | **Sideways slide for Settings depth:** Settings → category → sub-page slides in about 30 dp from the right with a fade, 300 ms; back reverses it, so you feel which way you went. | Material shared axis ([Google Codelabs](https://codelabs.developers.google.com/codelabs/material-motion-flutter)) | S | You |
| 98 | **Whole tile grows into its page:** a tapped album or playlist capsule expands into the page, its text cross-fading, 300 ms. Extends the cover flight from the cover alone to the whole tile. | Material container transform, Flutter `OpenContainer` ([Google Codelabs](https://codelabs.developers.google.com/codelabs/material-motion-flutter)) | M | Browse + Design |
| 99 | **Predictive back:** while the back gesture is dragged, the page shrinks to about 90% and shows the page behind it; letting go finishes or cancels. | Android 14+ ([Android Developers](https://developer.android.com/design/ui/mobile/guides/patterns/predictive-back)); Flutter builder ([Flutter docs](https://docs.flutter.dev/platform-integration/android/predictive-back)) | S | Design |
| 100 | **Mini player opens under the finger:** the expand into Now Playing follows the drag 1:1, and on release a spring finishes it either way depending on speed, not a fixed 500 ms run. | YouTube Music "swipe anywhere" player ([9to5Google](https://9to5google.com/2025/09/11/youtube-now-playing-2025-redesign/)); Apple Music swipe on the mini player ([9to5Mac](https://9to5mac.com/2025/11/04/ios-26-1-gave-apple-music-convenient-new-trick/)) | M | Playing |
| 101 | **Centred dialogs:** fade in while growing from 90% to 100% over 200 ms, ease-out; leave with a 150 ms fade only; the dim layer behind fades to about 50%. | Material fade pattern ([Material](https://material.io/design/motion/the-motion-system.html)) | S | Design |
| 102 | **Calm springs for anything you fling** (mini player, swipe rows, dialogs dragged away): no bounce for fades and colour, only a slight settle for movement. | Material 3 Expressive springs: effects stiffness 1600 damping 1, movement stiffness 380–700 damping 0.8–0.9 ([pub.dev](https://pub.dev/documentation/m3e_slider/0.0.2/common_m3e_common/M3EMotion-class.html)) | S | Design |
| 103 | **Mini player and nav stay put during page changes;** only the content area swaps, so the screen feels anchored. | Spotify and Apple Music behaviour ([MacStories](https://www.macstories.net/stories/ios-and-ipados-26-the-macstories-review/3)) | S | Browse |

### Lists and scrolling

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 104 | **Stagger only the first screenful:** about 8 rows, 30–50 ms apart, whole cascade under 500 ms; rows scrolled into view later just appear. (DESIGN.md's 60 ms, capped.) | Material choreography ([Material](https://m1.material.io/motion/choreography.html)); stagger rule of thumb ([Design Hubs](https://designhubs.pages.dev/motion/mo06-delay-and-stagger)) | S | Design |
| 105 | **Small row entrance:** fade plus a rise of 8–12 dp, 250 ms, ease-out; never slide in from the side. | `flutter_animate` fade and slide ([pub.dev](https://pub.dev/packages/flutter_animate)) | S | Design |
| 106 | **No replay on return:** coming back from an album keeps the list's scroll position and does not run the entrance stagger again. | Common pattern in big apps | S | Browse |
| 107 | **Stretch at the list ends** (Android 12+) instead of the old blue glow, on every scrolling screen. | Android 12 overscroll ([Android Developers](https://developer.android.com/about/versions/12/overscroll)); Flutter `StretchingOverscrollIndicator` ([Flutter API](https://api.flutter.dev/flutter/widgets/StretchingOverscrollIndicator-class.html)) | S | Design |
| 108 | **Pull to refresh Home's mixes:** a small round indicator grows with the pull, turns while loading, springs away when done; one tick at the trigger point. | Material 3 Expressive loading indicator ([9to5Google](https://9to5google.com/2025/05/16/material-3-expressive-loading-indicator/)) | M | Browse |
| 109 | **Collapsing header on album, playlist and artist pages:** big cover and title shrink and fade as you scroll; a small title fades into the top bar once the big one passes under it. | Collapsing header write-up ([ProAndroidDev](https://proandroiddev.com/jetpack-compose-tutorial-replicating-dribbble-audio-app-part-3-dc1fee748982)) | M | Browse |
| 110 | **Sticky play button:** the round play button scrolls up with the header, then docks in the top bar when the header collapses. | Spotify playlist pages (common pattern) | S | Browse |
| 111 | **Parallax cover:** the header cover moves at half the scroll speed, and grows a little (to about 110%) when you pull down past the top. | Flutter stretch header (`SliverAppBar.stretch`, [Flutter API](https://api.flutter.dev/flutter/material/SliverAppBar/stretch.html)) | S | Browse |
| 112 | **Header tint deepens on scroll:** the cover-colour fade at the top turns into solid ground as you scroll, so the title on the top bar stays readable. | Apple Music tinted pages ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)) | S | Design |
| 113 | **Nav pill tucks away on scroll down** and slides back on scroll up (200 ms); the mini player stays. | Apple Music, iOS 26 ([MacStories](https://www.macstories.net/stories/ios-and-ipados-26-the-macstories-review/3)) | S | Browse |
| 114 | **Tap the active tab to go back to the top:** smooth scroll capped at about 400 ms; from far down, jump close first, then glide. | Common Android and iOS pattern | S | Browse |
| 115 | **Soft fade at the right edge of shelves** (about 16 dp) so it's clear there's more to swipe. | Common pattern; same edge mask idea as `marquee_transition` ([pub.dev](https://pub.dev/packages/marquee_transition)) | S | Design |
| 116 | **Shelves snap to the start of a card** after a fling, with a soft slow-down. | Spotify and YouTube Music shelves (common pattern) | S | Browse |
| 117 | **Removed rows fold away:** the row's height closes over 200 ms and the rows below glide up, never a jump. | Flutter `AnimatedList` ([Flutter API](https://api.flutter.dev/flutter/widgets/AnimatedList-class.html)) | S | Design |
| 118 | **Drag to reorder lifts the row:** it grows to about 103% with a cover shadow, other rows part smoothly, and a light tick on each swap. | Namida queue and swipe actions ([GitHub](https://github.com/namidaco/namida)) | S | Playing |
| 119 | **Swipe affordance:** the icon behind a swiped row grows from 60% to full size and colours in once you pass the trigger point (about 40% of the width), with one tick right there. | Namida swipe actions ([GitHub](https://github.com/namidaco/namida)); Android `SEGMENT_TICK` ([Android Developers](https://developer.android.com/reference/android/view/HapticFeedbackConstants)) | S | Design |

### Buttons and controls

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 120 | **Play/pause morph:** the two bars bend into the triangle and back in one 200–250 ms movement, not an icon swap. | Flutter `AnimatedIcons.play_pause` ([Flutter API](https://api.flutter.dev/flutter/material/AnimatedIcons-class.html)); YouTube Music testing play↔pause animations ([Android Authority](https://androidauthority.com/youtube-music-revamped-icon-animations-apk-teardown-3731086)) | S | Design |
| 121 | **Buffering ring on the play button:** a thin amber arc turns round the play circle, but only if starting takes more than 300 ms. | Wavy progress round play/pause in Material 3 Expressive media ([Android Developers Blog](https://android-developers.googleblog.com/2025/08/introducing-material-3-expressive-for-wear-os.html)) | S | Playing |
| 122 | **Skip nudge:** next and previous icons shift 4 dp in their direction and back (150 ms) while the cover leaves that way. | YouTube Music skip animations in testing ([Android Authority](https://androidauthority.com/youtube-music-revamped-icon-animations-apk-teardown-3731086)) | S | Playing |
| 123 | **Shuffle and repeat "on" look:** the icon turns amber with a small dot under it (150 ms colour fade); repeat-one gets a small "1" that pops in. | Spotify-style dot under active toggles (common pattern); rounded repeat icon in YouTube Music ([9to5Google](https://9to5google.com/2025/10/23/youtube-music-new-icons/)) | S | Playing |
| 124 | **Like stays in step everywhere:** the heart in the row, mini player and Now Playing all fill at the same moment with the same animation. | Spotify heart write-up ([Spotify Design](https://spotify.design/article/bringing-the-spotify-heart-to-life)) | S | Design |
| 125 | **Soft press highlight instead of a spreading ripple** on dark pills and rows: fill to surface-2 at once, fade back over 150 ms. | Apple HIG: brief, precise feedback over showy motion ([Apple](https://developer.apple.com/design/human-interface-guidelines/motion)) | S | Design |
| 126 | **Pressed look shows on touch-down within one frame;** the action fires on lift. No 100 ms wait before the highlight in scrolling lists. | Apple HIG motion ([Apple](https://developer.apple.com/design/human-interface-guidelines/motion)) | S | Design |
| 127 | **Switch knob stretches while it travels** (a little wider mid-way), 200 ms, while the track fades to amber. | Material 3 switch behaviour ([Material](https://m3.material.io/components/switch/overview)) | S | Design |
| 128 | **Segmented choice thumb slides** between options like the nav pill, 250 ms, standard curve. | Sliding pill nav indicators ([pub.dev](https://pub.dev/packages/capsule_nav_bar)) | S | Design |
| 129 | **Nav icons: outline when idle, filled when active,** swapped with a 150 ms cross-fade as the pill arrives. | Material nav guidance via SAP Fiori ([SAP](https://www.sap.com/design-system/fiori-design-android/v25-8/components/m3-standard-components/navigation-bar/usage)); Flutter `NavigationIndicator` ([Flutter API](https://api.flutter.dev/flutter/material/NavigationIndicator-class.html)) | S | Design |
| 130 | **Slider knob grows while held** (48 → 56 px at 1080 wide) and shows a small value pill above it with steady-width numbers. | Flutter slider value indicator ([Flutter API](https://api.flutter.dev/flutter/material/SliderThemeData/showValueIndicator.html)) | S | Design |

### Now Playing

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 131 | **Seek ring thickens while dragged** (10 → 18 px at 1080 wide) and settles back on release. | YouTube Music scrubber gets thicker when touched ([9to5Google](https://9to5google.com/2025/09/11/youtube-now-playing-2025-redesign/)) | S | Playing |
| 132 | **Target time in the middle of the cover while seeking;** sound only jumps when you let go. | SoundCloud-style scrubbing with time preview ([SoundCloud](https://developers.soundcloud.com/blog/waveforms-let-s-talk-about-them)) | S | Playing |
| 133 | **Tap the end time to switch** between full length and time left ("−2:14"); remembered. | Common in Apple Music and Spotify | S | Playing |
| 134 | **Ring moves every frame,** smoothed from the player's position, not in one-second steps. | Spotify now-playing bar write-up ([DEV](https://dev.to/dev48v/spotifys-now-playing-bar-is-just-one-css-grid-a-ticking-width-5494)) | S | Playing |
| 135 | **Buffered part as a faint second arc** just ahead of the amber one. | Waveform players show buffering ([freeCodeCamp](https://www.freecodecamp.org/news/how-to-make-realtime-soundcloud-waveforms-in-react-native-4df0f4c6b3cc/)) | S | Playing |
| 136 | **Song change choreography:** cover leaves in the skip direction and the new one comes in (300 ms); title cross-fades with a 4 dp rise; background colour follows more slowly (600–800 ms). | Apple Music colour-tinted Now Playing ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)) | S | Playing |
| 137 | **Next song's colours worked out early,** so the tint change starts with the skip instead of after it. | Namida artwork colours ([GitHub](https://github.com/namidaco/namida)) | S | Playing + Core |
| 138 | **Next cover peeks in from the edge** while you drag the cover sideways; a soft rubber band if there's no next song. | Poweramp cover swipes ([Guiding Tech](https://www.guidingtech.com/best-poweramp-settings-tricks/)) | S | Playing |
| 139 | **Optional slow record spin** of the round cover (one turn every 20–30 s), easing to a stop over about 1 s on pause; off by default and off with reduced motion. | Vinyl player concepts ([Dribbble](https://dribbble.com/shots/1888600-Vinyl-Music-Player-Gesture-Based)); Framer vinyl player ([Framer](https://www.framer.com/marketplace/components/vinyl-player/)) | S | Playing |
| 140 | **Lyrics: tap a line to jump there;** scrolling by hand pauses auto-scroll, which comes back after 3 s or with a "Back to now" pill. | Apple Music lyrics ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)) | S | Playing |
| 141 | **Lyrics over a heavily blurred, darkened copy of the cover** (blur about 60, half black). Needs a DESIGN.md exception; see note below. | Apple Music ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)); Retro Music "Blur" style ([F-Droid](https://f-droid.org/en/packages/code.name.monkey.retromusic/)) | S | Playing |
| 142 | **Playing bars in rows:** three small amber bars move at staggered times (about 1.2 s loop, 150 ms apart) while playing and lie flat when paused. | Spotify playing indicator ([Spotify Design](https://medium.com/spotify-design/designing-a-new-foundation-spotify-for-desktop-58305f16ce72)); Apple Music wave bars ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)) | S | Design |
| 143 | **Mini player title cross-fades** (150 ms) when the song changes, instead of snapping. | Common pattern | S | Playing |

### Artwork and colour

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 144 | **Two or three colours from each cover,** with saturation held down and ink text checked for contrast before use. | Apple Music, per write-up ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)); desaturated colours on dark ([Material](https://m2.material.io/design/color/dark-theme)) | S | Design |
| 145 | **Colour picking off the main thread on a tiny copy** (about 64 px). Don't use `palette_generator`, which is discontinued. | Discontinued notice ([pub.dev](https://pub.dev/packages/palette_generator)); `ColorScheme.fromImageProvider` ([Flutter API](https://api.flutter.dev/flutter/material/ColorScheme/fromImageProvider.html)) | S | Design |
| 146 | **Save cover colours by album** so the tint is there at once next time, with no fade-in delay. | Common pattern | S | Core |
| 147 | **Covers fade in over 150–200 ms** on a disc already painted in the saved colour, never a grey or white flash. | Common pattern | S | Design |
| 148 | **Two-layer cover shadow:** a wide soft one plus a tight one close to the cover, both slightly tinted by the cover colour; both soften when paused. | Apple Music layered shadow ([Blake Crosley](https://blakecrosley.com/guides/design/apple-music)) | S | Design |
| 149 | **Hairline ring on covers** (1 px, ink at about 8%) so dark covers don't melt into the dark ground. | Common pattern in dark-theme players | S | Design |
| 150 | **Auto-darken light covers** behind text and lyrics, so white text always reads. | Symfonium overrides its blur when the cover is too light ([Symfonium](https://support.symfonium.app/t/blurry-background-isnt-blurry/4122)) | S | Design |
| 151 | **Missing cover = gentle colour disc** made from the title (same title, same colour) with its first letter, so gaps look planned. | Common pattern in local players | S | Design |
| 152 | **Decode covers at the size shown,** so long lists of round covers scroll without stutter. | Flutter image `cacheWidth` ([Flutter API](https://api.flutter.dev/flutter/widgets/Image/cacheWidth.html)) | S | Design |
| 153 | **Dark-theme text levels:** keep main ink off pure white (Serene's `#F4F1EA` already is) and use the 62% / 38% levels for every second line and hint. | Material dark theme ([Material](https://m2.material.io/design/color/dark-theme)) | S | Design |

### Typography

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 154 | **Steady-width numbers** for all times, counts, timers and stats (Inter has them), so "1:11" and "1:48" take the same space and nothing wobbles. | Tabular figures ([Piccalil.li](https://piccalil.li/blog/control-changing-numbers-with-font-variant-numeric)); Flutter `FontFeature.tabularFigures` ([Flutter API](https://api.flutter.dev/flutter/dart-ui/FontFeature/FontFeature.tabularFigures.html)) | S | Design |
| 155 | **Scrolling long titles only on Now Playing and the mini player:** wait 1.5–2 s, scroll at about 30 dp/s, pause 1 s at the end, about 40 dp gap, soft faded edges. Everywhere else, a plain "…". | `marquee` and `marqueer` options ([pub.dev](https://pub.dev/packages/marquee), [pub.dev](https://pub.dev/packages/marqueer)); complaints about slow or resetting scroll ([Spotify Community](https://community.spotify.com/forum/en/discussion/5247884/all-platforms-better-handling-of-longer-song-album-and-artist-names)) | S | Design |
| 156 | **Only one title scrolls at a time,** and it stops while you're touching the screen. | Spotify users find a moving ticker irritating ([Spotify Community](https://community.spotify.com/t5/Android/Moving-and-irritating-track-info-ticker/td-p/1704217)) | S | Design |
| 157 | **Long-press a cut-off title to read it in full** in a small centred dialog. | Users can't read long classical titles ([Spotify Community](https://community.spotify.com/t5/iOS-iPhone-iPad/Impossible-to-read-title-of-long-tracks/td-p/539922)) | S | Design |
| 158 | **Natural times and counts:** "3:07" not "03:07", hours only when needed, "1 song" / "12 songs", playlist length as "1 h 12 min". | Common pattern (Apple Music, Spotify) | S | Design |
| 159 | **Spacing rhythm on a 4 dp grid** with three gaps: 8 dp inside a group, 16 dp between groups, 24–32 dp above a section title and 12 dp below it. | Material 8 dp grid ([Material](https://m2.material.io/design/layout/spacing-methods.html)) | S | Design |

### Loading and empty

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 160 | **No loader for short waits:** show skeletons only after about 300 ms, and once shown keep them at least 300 ms so they don't flash. | Nielsen Norman Group ([NN/g](https://nngroup.com/articles/skeleton-screens/)) | S | Design |
| 161 | **Skeletons in Serene's shapes:** round cover circles and pill text bars, with a slow, faint sweep (about 1.5 s, ink at 4–8%). | `flutter_animate` shimmer ([pub.dev](https://pub.dev/packages/flutter_animate)) | S | Design |
| 162 | **Results that arrive later never shuffle rows already on screen;** new groups fade in below. | Common pattern | S | Browse |
| 163 | **Failed shelf stays in place** with a calm "Couldn't load · Try again" pill, not a full error page. | Common pattern (Spotify, YouTube Music) | S | Browse |
| 164 | **Empty-state art moves once:** a single petal drifts and stops, no endless loop. | Apple HIG: no motion for its own sake ([Apple](https://developer.apple.com/design/human-interface-guidelines/motion)) | S | Design |
| 165 | **Mini player while buffering:** a slow travelling shimmer along its progress line instead of a spinner. | Material 3 Expressive loading for short waits ([9to5Google](https://9to5google.com/?p=672684)) | S | Playing |

### Feedback (toasts, haptics)

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 166 | **Snackbar as a pill just above the mini player:** rises 16 dp with a fade (200 ms), stays 4 s, or 6–8 s with Undo; one at a time, a new one replaces the old. | Material snackbars ([Material](https://material.io/components/snackbars)) | S | Design |
| 167 | **Snackbars name the thing and offer a way there:** "Added to Evening Calm · View". | Material confirmation guidance ([Material](https://m2.material.io/design/communication/confirmation-acknowledgement.html)) | S | Design |
| 168 | **Confirm in place where you can:** the Add button turns into a tick for about 1.2 s, so no snackbar is needed. | Material acknowledgement ([Material](https://m2.material.io/design/communication/confirmation-acknowledgement.html)) | S | Design |
| 169 | **One haptic per meaning:** confirm on like, add and download done; reject on a failed action; gesture-start when a drag begins; segment tick at swipe thresholds. | Android haptic constants ([Android Developers](https://developer.android.com/reference/android/view/HapticFeedbackConstants)) | S | Design |
| 170 | **Haptic on the same frame as the visual moment** (the heart fills, the threshold is crossed), never after the animation ends. | Android haptics principles ([Android Developers](https://developer.android.com/develop/ui/views/haptics/haptics-principles)) | S | Design |
| 171 | **No haptics for automatic events** (song changes, timers ending) and a single "Vibration" switch in Settings. | Apple HIG: pair, don't flood ([Apple](https://developer.apple.com/design/human-interface-guidelines/motion)) | S | You |
| 172 | **Download mark finishes with a pop:** a ring fills around the mark, then the amber arrow pops (100% → 115% → 100%, 250 ms). | Common pattern (Spotify download arrow) | S | Design |

### Stats and charts

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 173 | **Big numbers count up** (minutes listened, songs played): 800–1200 ms, ease-out, starting when they come on screen, once per visit, with steady-width digits. | Numbers as the main graphic in Wrapped ([Alex Jimenez](https://alexjimenezdesign.substack.com/p/three-design-elements-that-made-spotify)) | S | You |
| 174 | **Bars grow from the baseline** on first show, 30–40 ms apart, 500 ms ease-out. | Animate to explain, sparingly ([Observable](https://observablehq.com/blog/effective-animation)) | S | You |
| 175 | **Switching week / month / year moves bars from old to new values** (300 ms) instead of redrawing from zero, so the change is visible. | Animate to show change ([Geckoboard](https://www.geckoboard.com/blog/to-animate-or-not-to-animate/)) | S | You |
| 176 | **Slide a finger across the chart** to read each day's value in a small pill, with a light tick per bar. | Common pattern in phone charts ([Toptal](https://www.toptal.com/designers/data-visualization/mobile-data-visualization)) | S | You |
| 177 | **Round charts draw clockwise from 12 o'clock,** matching the round progress ring. | Common pattern | S | You |
| 178 | **Recap one card at a time:** tap to go on, with thin segmented progress bars across the top. | Spotify Wrapped story format ([Spotify Engineering](https://engineering.atspotify.com/2024/1/exploring-the-animation-landscape-of-2023-wrapped)) | M | You |
| 179 | **Reduced motion: numbers and bars show their final values at once.** | Chart animation and reduced motion ([Geckoboard](https://www.geckoboard.com/blog/to-animate-or-not-to-animate/)) | S | You |

### Onboarding and splash

| No. | Idea | Seen in | Size | Owner |
|----|------|---------|------|-------|
| 180 | **Native splash and Flutter bloom line up:** same blossom, same size and spot on the ground colour, so the hand-over can't be seen. | Android splash screen API ([Android Developers](https://developer.android.com/develop/ui/views/launch/splash-screen)) | S | Design |
| 181 | **Splash icon motion under 1 s;** go to Home as soon as it's ready rather than finishing a long intro. | Android advises no more than 1000 ms ([Android Developers](https://developer.android.com/develop/ui/views/launch/splash-screen)) | S | Design |
| 182 | **Home rises in under the last petals** (about 200 ms overlap), never after a blank frame. | Material choreography ([Material](https://m1.material.io/motion/choreography.html)) | S | Design + Browse |
| 183 | **Warm start skips the bloom** and goes straight back to the last screen. | Splash is dismissed on first frame ([Android Developers](https://developer.android.com/develop/ui/views/launch/splash-screen)) | S | Design |
| 184 | **First-run steps (2–3 at most)** with a sideways slide between them and small progress dots; can be skipped. | Material shared axis for steps ([Google Codelabs](https://codelabs.developers.google.com/codelabs/material-motion-flutter)) | M | You |

### Notes on this pass

- **Clashes with DESIGN.md:** #141 (blurred cover behind lyrics) goes against "nothing has shadows, glow or glass", and #148 changes the cover shadow values. Material 3 Expressive's shape-morphing play button was left out because it breaks the "circles and pills only" rule; #120 and #121 keep the circle. The user decides.
- **DESIGN.md's 60 ms stagger:** #104 suggests capping the cascade rather than changing the step.
- **Sources:** several timings come from Flutter's copy of Material's tokens and from third-party write-ups (Blake Crosley's Apple Music guide uses its own example values, not Apple's code). The YouTube Music button animations were seen in a test build and may never ship. A few rows say "Common pattern" where no single page described it.
