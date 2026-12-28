# Changelog

All notable changes to Serene Music. Newest first.

## [Unreleased]

## [1.1.3] (28 Dec 2026)

Everything from the five test versions below, and a little more.

### Added
- **The size of each theme effect:** Off, Small, Normal or Large for taps, tabs, pages, play, next, like and the rest, in Imported themes. It works with every theme, and the effect plays when you choose

### Changed
- Pull requests with only text in them no longer wait for the app and core tests

## [1.1.3-beta.5] (28 Dec 2026)

The fifth test version of 1.1.3. Theme makers can write their own animations, and Furina's theme can move the way it was made to.

### Added
- **Themes can bring their own animations**, written in code. The code runs in a locked box that can only draw: no internet, no files, and nothing about your music or your account. Code that freezes or is too heavy is stopped, and the rest of the theme keeps working
- **A switch for a theme's own animations** in Imported themes
- **Film strips in themes:** many drawings in one picture, played one after another, for ribbons, curtains and bows
- **Windows: the app icon follows the theme** on the taskbar, the desktop, the Start menu and beside the clock. Or pick one in Settings, Look and feel. On Android a theme offers its icon
- **The log says more:** how smooth each page was every minute, each effect with its late frames, themes as they are put on, and each step of closing

### Changed
- **The weekly backup is made by your server.** Your device no longer collects everything and uploads it each week.
- An effect draws fewer pieces on a device that cannot keep up

### Fixed
- **Freezes and stutter with a theme on:** its pictures are made ready once instead of in every frame, and its effects before the first tap
- **Less work while a song plays with a theme on:** the ring round the cover draws 20 times a second instead of up to 120
- **Windows:** closing Serene no longer crashes it or says "Not responding"
- **Windows:** a theme's opening fills the window instead of a strip in the middle
- **Stats:** songs, artists, albums and genres can be tapped, on the phone and the PC
- A theme's sky with a gradient from top to bottom shows its colours
- **One artist, one entry:** an artist saved on two devices, or listed twice by a music catalogue, becomes one again with all their songs and plays. Two people who share a name stay apart when nothing shows they are the same
- Changing a song's source no longer gives an error when the sheet closes first
- A weekly backup that fails no longer starts over each time the internet returns

## [1.1.3-beta.4] (28 Dec 2026)

The fourth test version of 1.1.3. Whole new looks from GitHub, and a choice of app icon on Android.

### Added
- **Themes from GitHub** in Settings, Look and feel, Imported themes, on Windows and Android. Paste a link, see the theme in its own colours, and add it. A theme brings its colours, letters, pictures, effects when you press things, and its own opening
- **Turn off the parts of a theme you don't want:** the opening, the effects (all, or some), the ring, the pictures or the letters
- **What's new in a theme** shows before you update it
- **Pick the app icon on Android:** Serene, Hu Tao or Furina. Or put a second icon on the home screen and keep the usual one

### Changed
- Nothing about Serene's own look. It stays as it is until you choose a theme

### Fixed
- **Windows:** Serene no longer stays open in the background after you close it

## [1.1.3-beta.3] (27 Dec 2026)

The third test version of 1.1.3. A new look for the PC app that you can make your own, and popular songs first.

### Added
- **Make the PC app your own** in Settings, Look and feel. A colour for the whole app and one for the buttons and what is playing, each from eight or mixed by you, how much colour there is, and how round it is. The colour no longer changes with the song
- **Choose how big things are on a PC:** everything together, and the covers and big names by themselves
- **Eight pictures for the top of Home on a PC**, your own picture, or none
- **Popular songs first.** An artist's songs are in the order the world plays them, and in search a popular song gets a small push up. The numbers come from Deezer and need no key
- **The playing song beside the page on a PC**, with its lyrics, what is next and the artist. A button in the player bar shows or hides it
- **Moods to play from the PC's Search page**, with your recent searches and the artists you play. The best match shows large above the results

### Changed
- **A new look for the PC app.** Rounded panels, clear covers and names, a picture on Home, shelves you can page through, and new made-up covers for mixes
- **Play stays at the top on a PC** while you scroll through a playlist, an album or an artist
- **The Library on a PC opens as covers.** The button at its top right brings the list back
- The Library, and the playlists beside it on a PC, go by what you played last. What you start moves to the top at once
- **Stats, Listening history, For you now, Ask Serene and Profile** fill the window on a PC. The hours and weekdays, and your top songs, artists, albums and genres, stand side by side
- **"For you now" on a PC** starts with the mix for the time of day
- Settings are wider on a big window

## [1.1.3-beta.2] (27 Dec 2026)

The second test version of 1.1.3. Pictures on every Windows PC, a quicker start, and seven new things.

### Added
- **Failed downloads stay on the Downloads page** with the reason in plain words, a Retry button and one to take them off the list.
- **Music folders are looked through when Serene opens**, so songs you added or removed show up by themselves.
- **Long lists in the car** go on under "Show more" instead of stopping at 100.
- **Windows asks first** when one click on the volume line would make the sound very loud while music plays.
- **Windows shows downloads on the taskbar icon** as a bar that fills up.
- **"Open when the PC starts"** in Settings, This PC. Serene then waits beside the clock and no window opens. Off unless you turn it on.
- **The log says how downloads are set.**

### Changed
- **Smart downloads on a phone** leave out songs from your daily mixes that you mostly play on another device, such as a PC. Songs you like, songs you download yourself and what a PC saves stay as they were.

### Fixed
- **A power cut while a song is being saved** can no longer leave an empty song that counts as downloaded.
- **Downloads and streams** work with servers that write "Bytes" with a capital.
- **The Windows log** no longer warns about a missing file cache for each song.
- **Pictures on a Windows PC** no longer fail because Windows does not know the picture servers' certificates yet: Serene brings the web's list along, as its core already did.
- **The code for a sent log** is 8 letters, not 12.
- **The log says why** a secure connection failed.
- **Slow after opening**, most of all on older PCs: a few long look-ups in the listening history at once kept everything else waiting. Short questions now have a way of their own, and waiting for the database no longer holds up the rest.
- **Home on Windows** checks albums you stopped partway one at a time, not ten at once.
- **Artist pages** count how often you played an artist and their songs once, not again for each visit.

## [1.1.3-beta.1] (27 Dec 2026)

The first test version of 1.1.3. Send a log with a code, updates that install themselves, and the pictures that were missing on Windows.

### Added
- **Send log.** About Serene can put the log online and give you a short code to pass on. The log is locked with that code and deleted after 3 days. On Windows, "Send Serene log" in the Start menu does the same when Serene does not open.
- **Updates download by themselves** on Wi-Fi, on Windows and Android. Then one button restarts Serene into the new version, with no install window. Android needs version 12 or newer for this; older phones keep the install screen.
- **An update you leave alone installs when Serene is not in use:** on Windows when you close it, on Android once it is hidden and nothing plays. "Not now" stops that.
- **Much fuller logs, on Windows and Android:** what you pressed, the messages you saw, pages that did not load, each request that failed or was slow, how the music comes in minute by minute, what the sound engine complains about, and how Serene is set. What you type is never written down.
- **Windows tells its side too:** the PC and its processor, which speakers play and how loud, sleep and wake, a window that stops answering, and crashes outside Serene's own code. Android adds battery saver, heat, free memory and data saver.
- **"What happened last, in order"** at the top of the log file: the newest lines of everything together.

### Fixed
- **Playlist pictures on Windows** that are kept on the PC never loaded: Serene took their Windows path for a web address.
- **A picture that fails is tried again** after 2, 10 and 40 seconds, on Windows and Android, instead of staying empty until you leave the page.
- **The log names missing pictures:** the page, where the picture comes from and why it failed, and which songs, albums and artists have no picture at all.
- **Your name in a Windows folder path** is taken out of the log.
- **Fixes the phone had and Windows did not:** radio for albums and artists, songs by blocked artists greyed out, a recent song or radio on Home plays when you open it, and no downloaded arrow on songs.
- **Windows logs were missing the core:** searching, sources, streaming, downloads and sync wrote nothing there. Now they do, as on Android.

## [1.1.2] (27 Dec 2026)

Everything from the three test versions below, and a little more.

### Fixed
- **App updates start downloading at once.** Serene downloads them itself. Android's own downloader could leave them at 0 MB for minutes.
- **An app update carries on by itself** after a lost connection or a closed app, and the log says why it waits.

### Removed
- **The "Downloaded" arrow on album pages.** The download button already shows it.

## [1.1.2-beta.3] (26 Dec 2026)

The third test version of 1.1.2. Search is much quicker, songs start sooner on a slow signal, and sources update by themselves.

### Added
- **Sources update by themselves** when you open Serene. Turn it off in Settings, Music sources, Updates.
- **What a source update changes** is shown with the update, and on the source's own page.

### Fixed
- **Songs on a slow signal** are no longer dropped and started over after 5 seconds of loading.
- **A song starts sooner on a slow signal:** it plays once the first 3 seconds are in, not 13, and the songs after it wait until its start has loaded.
- **A song you tap** no longer waits for the one before it to find its address.

### Changed
- **Search shows results much sooner:** the best matches of every source come first, and the rest is saved behind them.
- **Saving what a search finds** takes about half the time, and much less when it was found before.
- **A source that says it is asked too often** (mostly MusicBrainz) is left alone for 3 minutes, so searches and album pages don't wait for it.
- **Album pages** ask Deezer, iTunes and MusicBrainz at the same time, and stop waiting once two agree.
- **Ask AI** keeps iTunes for songs the other sources don't have, so the next search doesn't wait for it.
- **No download icons** in Home, Search and Library. A playlist or album still says it on its own page.

## [1.1.2-beta.2] (26 Dec 2026)

The second test version of 1.1.2. Search, artist pages and Ask AI no longer hang behind each other, and the log says much more about sound.

### Added
- **Remove from this playlist** when you hold a song in a playlist, with an Undo that puts it back in its place.
- **The log shows** every change of Serene's volume, which copy of a song plays, where the sound goes, how loud the song itself is, and why a cover didn't load.

### Changed
- **Search:** a new search ends the old one, and the same search again within 10 minutes is there at once.
- **Artist pages** no longer wait long for a photo or similar artists.
- **Saving what a search finds** is much quicker in a big library.
- **Ask AI** takes the first source that has the right song, and moves to your next free key as soon as one is overloaded.
- **Songs no longer show a download icon** in lists, playlists and albums.
- **Smart downloads off** only stops songs being kept. The coming songs still load ahead.
- **Fewer sync rounds** while nothing changes.

### Fixed
- **Ask AI with a mood** suggests songs that fit it, not the ones you already play all the time.
- **A song whose link breaks** is tried again sooner, and a new version is saved while the old one still plays.
- **Notifications** lower the music only when the setting says so.
- **Missing covers:** the song's own cover is looked up first, and gets more time.

## [1.1.2-beta.1] (25 Dec 2026)

A test version with more than 240 fixes. Playing, downloads, import, sync and the car are all steadier.

### Added
- **Tap a coming song in the queue** to jump straight to it.
- **Radio buttons** on artist and album pages.
- **Update all** for sources.
- **Artist pages for people with the same name:** each one has their own page and photo. Mixed ones come apart as their songs are read again.
- **The log says more** about closes and crashes: restarts, what Android did, and Android's own crash report.
- **Serene for Windows** comes with this release for the first time.

### Changed
- **The microphone never pauses the music,** so "Hey Google" can stay on.
- **Normalise volume works on every song.** Saved songs are measured on the phone, once, after they are saved.
- **Counts, storage and stats update by themselves.**
- **Play on the notification, the widget and the tile** works while another app plays.
- The monthly number on the downloads page says it counts downloads.

### Fixed
- **Serene could crash** after being closed and opened again, when the old player was left behind.
- **Loud songs were turned down about three times too far** with Normalise volume on.
- **Quick taps, a lost signal and taken-out songs** no longer play or skip the wrong song.
- **A dead link never costs the saved copy,** and one slow source no longer holds up the rest.
- **Another artist's song of the same name** no longer plays instead.
- **Downloads** carry on after a closed app, a lost connection or a pause.
- **Import** waits while the internet is out and never writes a playlist twice.
- **Sync** no longer loses changes when two devices' clocks differ.
- **The alarm** rings again on every chosen day.

### Removed
- Skip silence and balance, which did nothing on phones.

## [1.1.1] (24 Dec 2026)

All your playlists come over at once with every song showing, and your devices follow each other quickly. Includes everything from 1.1.1-beta.1.

### Changed
- **An imported playlist shows every song straight away.** Tap any of them to play it; Serene looks up the rest in the background and fills in the covers. A song found for one playlist is found for all.
- **A new device fills up much faster.** After signing in, your playlists come first, then their songs, and your play history last, many pages at once. Everything shows as it comes in, and a playlist you open jumps the queue.
- **A first sync that breaks off** carries on where it stopped, and is no longer given up on after two minutes while it is getting somewhere.
- **The Library says how far it is** while your data is coming in.
- **Importing a playlist you already have makes no copy.** Only the songs it is missing are added, and the zip's list says which playlists are in your library.
- **Your other device is always in sight.** A line above the mini player says what it plays, on every tab, with a pause button. Tap it to move through the song, skip, shuffle, repeat and change the volume. It was hidden on Home before.
- **Small playlists are imported first,** so a huge one no longer holds up the rest.

### Added
- **Import your listening history from its zip:** pick the zip Spotify sent you, no need to unpack it. Serene sees by itself whether a zip holds playlists or your history.
- **Play here instead:** move the music from your other device to this one, with its queue and its place in the song. Opening Serene while the other device plays asks where to go on. You can also play something else here; the other device carries on.
- **Delete a playlist from the Library:** hold it and choose Delete playlist.

### Fixed
- **"Saving songs" no longer stays for hours** when the songs only wait for the charger or Wi-Fi.
- **Pausing your other device works while it is syncing.** It didn't listen until a whole sync was done, so a pause could go unheard for minutes. A device that doesn't answer is now named after 8 seconds, instead of looking paused.
- **Importing all playlists from a zip:** one damaged file no longer stops the rest, and a playlist named only with signs is no longer left out.

## [1.1.1-beta.1] (24 Dec 2026)

### Added
- **Import all playlists at once:** pick the zip with your Spotify playlists, tick the ones you want, and their songs are found in the background, one playlist after the other, also after a restart.
- **Delete a playlist,** in its menu. It asks first; the songs and downloads stay.
- **A smaller app file for emulators** on a PC.

### Fixed
- **The player no longer waits for ever on "no connection"** for a song no source has: the internet is really tested, and the song is skipped when it works.
- **A saved song that can't start at its saved place** plays from the beginning instead of losing its link.
- **Ask AI** no longer waits 45 seconds on a busy service: the lighter model gets its turn.
- **Artist names with a comma** stay whole when a playlist file is imported.
- **The network is asked for again** at every check, so a missed change no longer leaves Serene thinking there is none.
- **The log says how far an update is** and why it waits.

## [1.1.0] (24 Dec 2026)

Your devices work together, songs other people uploaded get found, big playlists come in whole, and a long list of fixes.

### Added
- **See and control your other device:** Home shows what it is playing, with play, pause, skip and volume. The music stays where it is. Nothing is shown during a private session.
- **Songs from your other devices are saved overnight** on Wi-Fi and the charger. The switch is under Settings, At night.
- **A wider search** when no source has a good match: ordinary uploads are looked through, with covers, karaoke, slowed versions and mixes left out. No AI key needed.
- **Your AI judges unsure uploads,** with free keys only and once per song. If it isn't sure, you choose.
- **Wrong song,** in the song menus: that upload is never used for the song again. With Undo.
- **Import from a file** (such as an Exportify export), a warning before the import when Spotify shows only 100 songs, songs saved as they are found, carrying on after a restart, and a log of every import.
- **One passphrase for all keys,** remembered on the phone, encrypted, until Lock now.
- **Beta updates** switch in About, off by default.
- **Sign out everywhere,** as its own button.
- **Save the logs to a file.** They now also say when starting, drawing or loading was slow, and record sign-ins and sign-outs.

### Fixed
- **Music no longer stops and starts** when something on the phone opens the microphone for a moment.
- **Links YouTube refuses** are asked for again through other apps (Serene DLP 0.3.2 and later).
- **When no source plays three songs in a row,** Serene stops and says why.
- **Mobile data is used only for the song playing and the next two.** Hotspots count as mobile data, and Download asks first.
- **Signing out only signs out this device.** A weak signal no longer looks like a sign-out, and Serene says so when a sign-in has really ended.
- **A busy AI service** is asked again, then its lighter model. The songs of an answer are found side by side.
- **AI settings no longer break** when a key test answers late.
- **The Sign in button** no longer opens the name editor.
- **The app stays upright,** and phone shaped in a wide window.
- **No more stripes** in the background colours, and the top bar on a scrolled page matches the page.
- **Settings no longer stay blank** on a quick scroll, songs stay on screen during a sync, and covers are kept for two minutes after leaving the app.
- **Start-up checks are tried again** when the app was started without its screen.

### Changed
- **Moving background** is a switch in Settings, off by default.
- **Less work on slow devices:** animations switch off when a device can't keep up, moving parts repaint only themselves, and long lists build only the rows near the screen.

## [1.0.9] (24 Dec 2026)

The big one: a Play button that fits the moment, the car, your own AI, and downloads that keep going.

### Added
- **One Play button on Home** that picks for the time of day and your history. Two quick skips change its direction.
- **For you now:** mixes for the moment, an energy slider, trip mode, a time machine for past months, and forgotten favourites. Each song says why it is there.
- **Change what's next** on Now Playing: calmer, livelier, more like this, no more of this artist today, and "why this song?".
- **Find by memory:** when, where or how a song felt, from the listening history.
- **The car:** Android Auto lists and spoken searches, music that starts on the car's Bluetooth (off until switched on), and songs for driving.
- **Pass the aux:** passengers scan a code and add songs from their own phones, with no app or account.
- **Ask Serene, with your own AI keys:** up to 3 keys (Gemini, ChatGPT, Claude or another service) in your order. Ask for a playlist, steer the music, find a half-remembered song, have lyrics explained, get a music story, and help with unsure matches. Off until a key is added. Keys are encrypted and stay on the phone unless you save them to your account.
- **New sound options, all off at first:** start at the good part, DJ mix, a spoken DJ line and an equaliser.
- **A nightly check** on Wi-Fi and the charger saves likely songs and replaces dead ones.
- **Playback score:** how fast songs start and how often music stops, day by day, also in the log.

### Fixed
- **The app's own update keeps downloading when the app is hidden** and carries on after a dropped signal or a change of network. Android cut a hidden app's internet after 5 seconds.
- **Song downloads keep going when the app is hidden,** and sync runs again when you come back.
- **A refused link no longer comes back for the same song.** The search stopped waiting as soon as the source that had just refused answered; it now waits for another one.
- **More songs are found:** names written joined or apart count as the same, and a song with no good match is searched again by title, then by artist.

## [1.0.8] (24 Dec 2026)

Car buttons, voice notes and links that go bad early.

### Fixed
- **The music pauses while another app records** (a WhatsApp voice note) and carries on about a second after. In a car the music kept the Bluetooth link the microphone needs, so the note came out silent. It follows "Pause for phone calls", and an app start from the car's play button is covered too.
- **One press of play in the car no longer skips.** Some cars send the press twice, 7 ms apart, which counted as a double press (next). A second press within 150 ms is now the same press.
- **Previous goes back.** With repeat all, previous on the first song goes round to the last one instead of restarting. Pressed again within 5 seconds of restarting a song, it goes back a song.
- **A refused link for a coming song is replaced early,** while other songs still play, not when its turn comes.

### Changed
- **Memory the app has finished with is handed back to Android** when you leave the app, every 5 minutes in the background and when memory runs low. The log now tells the app's own memory from its files.
- **Clearer logs:** the core's lines carry their date (older ones say "no date"), and recordings, the sound given by Android, and each previous press are written down.

## [1.0.7] (23 Dec 2026)

A song you tap plays straight away, even just after opening the app.

### Fixed
- **A tap no longer waits for the song from last time.** At start-up the app loads the song you were on last time, which can take half a minute online on weak signal; a song tapped meanwhile waited for it. A tap, next or previous now stops that load and plays at once. On 23 Dec a downloaded song took about 25 seconds.
- **A tapped song no longer waits behind getting the next song ready.** Finding the next song's address (up to 16 s on weak signal) now happens off to the side; only the quick add to the playlist waits its turn, and a late one for an old song is dropped.

## [1.0.6] (22 Dec 2026)

Refused links, memory and half-saved songs.

### Fixed
- **A link the source refuses no longer looks like no signal.** mpv says only "Failed to open" for both; the player now asks the link itself, and a refused one (403, 404, 410) goes to the core at once, which drops it and tries another source. On 21 Dec this waited almost 3 minutes.

### Changed
- **Half-saved songs are kept for 3 days** between runs, with a map of the pieces already in, so playing one again only fetches the rest.
- **Less memory:** mpv keeps at most 16 MB ahead and 4 MB behind (was 150 MB and 50 MB), and at most 60 MB of pictures.
- **Clearer logs:** memory lines split out pictures from the player and core, and a song no source matches logs the five closest results and their scores.

## [1.0.5] (21 Dec 2026)

Smoother playback in the car and on weak signal.

### Fixed
- **A saved song no longer stalls when the next song fails to load.** The player reported the next song's loading error against the song playing, so a downloaded song was retried for minutes on weak data. The next song is now dropped and fetched afresh, and the song playing carries on.
- **A saved song never waits for internet.** If a phone copy fails it moves on instead of waiting for the connection.

### Changed
- **The song after next is saved ahead** while there is signal (the next song already was), following the Wi-Fi-only setting.
- **Fewer closes by Android:** the music service stays protected while paused, pictures held in memory are freed when you leave the app or memory runs low, and the log records memory use every 5 minutes.

## [1.0.4] (21 Dec 2026)

Offline playlists, clearer logs, and a steadier import.

### Added
- **Logs as Markdown:** "Share logs" makes a `.md` file with a summary, app closes and crashes, grouped problems, and sections by category (playback, Bluetooth and car, network, sync, sources, downloads, import).
- **More detail in the logs:** Bluetooth connects and disconnects, car and headset buttons, sound interruptions, network changes, why Android closed the app, the phone model, and the date when the day changes.

### Fixed
- **Offline playlists:** a playlist opens offline when any of its songs is downloaded, not only when all are.
- **"See each file"** sits under the import row, so tapping it no longer opens the file picker.
- **Import lookups timing out:** each source now looks up at most 4 songs at a time, instead of dozens queuing behind its speed limit until they timed out (iTunes timed out 191 times in one import).

## [1.0.3] (21 Dec 2026)

Finding imported songs is much faster.

### Changed
- **Sources share the work:** each waiting song goes to one search source, round them, so Deezer, YouTube Music and the rest search at the same time (32 songs at once). A song one source misses tries the others later; MusicBrainz only gets songs nobody else found. A source that stops answering rests for a minute. `Matcher` gains `import_sources` and `match_imported_on` (see CONTRACT-CHANGES.md).
- **Import progress page:** "See each file" opens a table with each file on the left and its songs found on the right. The settings row shows one short line.
- **Each song is saved as soon as it is found**, and stats follow along every 32 songs.

### Fixed
- **Plugin sync:** a plugin pulled from another device at the version already on the phone could not be saved ("NOT NULL constraint failed: plugins.kinds_json"), so sync retried it every round.

## [1.0.2] (21 Dec 2026)

Imported plays count straight away. Checked by tests in the cloud; the phone pass comes with the APK.

### Changed
- **Plays count at once:** each imported file is saved in one go as real plays, under a song made from its name, so stats, Year in music and the profile see them straight away. The background job then links each song to the real track and merges the two.
- **Repeat songs are reused:** a song already imported, or already in your library, is not looked up again, so later files are found almost at once.
- **Progress per file:** each file shows its plays and how many of its songs are found. A second import while one runs no longer resets the progress.
- **Stats refresh** as soon as an import step finishes.
- **Profile "Since"** uses your earliest play, imported ones included.
- **Stats: All time** tab, and **Your all-time Wrapped**, the recap story over your whole history.
- **Stats: weekday bars** name the busiest day (the white bar) and mark today in amber, so the white bar is no longer mistaken for today.
- **Stats: Pick dates** opens a calendar; typing dates failed with "Invalid format" unless they were in the phone's exact format.
- **Plays left waiting by 1.0.1** move into the history as the file "Earlier import". Importing the same files again never counts a play twice.
- **Api and library:** migration 0007 `import_songs`, `import_files`, `import_file_songs`; `LibraryStore` gains `import_songs`, `save_import_file`, `waiting_import_songs`, `set_import_song_status`, `import_files`, `first_play_at`; api `HistoryImportProgress` now lists files; new `first_play_at` (see CONTRACT-CHANGES.md).

## [1.0.1] (20 Dec 2026)

Listening-history import rebuilt for big histories. Checked by tests in the cloud; the phone pass comes with the APK.

### Added
- **Fast history import:** the core reads Spotify and Google Takeout files a piece at a time (50 MB in about 0.2 s on a PC) and saves every play by song name at once (100,000 plays in about 0.15 s). A background job then links each different song to a track, reports progress and carries on after a restart.
- **Several files at once** in Settings > History and Extras > Import from a file.
- **Same play from two accounts** (same song within a minute) counts once; plays under 30 s are left out.
- **Api:** `start_history_import`, `history_import_progress`, `resume_history_import`. Library: migration 0006 `history_import_pending` (device only, not synced) and six `LibraryStore` methods (see CONTRACT-CHANGES.md).

### Fixed
- **History import after the file picker:** the settings row could be rebuilt while the picker was open, so the import stopped or the app crashed ("Using ref when a widget is unmounted").
- **History folder:** Android doesn't let the app read .json files by folder path, so the button now opens the picker to select the files; the core also searches subfolders.

## [1.0.0] (9 Dec 2026)

Smart downloads with a recently played cache, picked and parallel downloads, first-time tips, and fixes for other music apps and slow starts. Checked by PC tests; the phone pass comes before release.

### Added
- **Recently played cache:** every song heard for 30 s or half its length is kept for 14 days. It becomes a download at 3+ plays on 3 days, 2+ on 4 days, or 1+ on 8 days (any order). One storage limit covers cache and smart downloads; cache songs are removed first, fewest plays then oldest.
- **Pick and download:** select songs in playlists, albums, Liked, Downloaded and Search and download them; up to 16 at once, with live marks. A 429 halves that source's number.
- **Downloading now** on the Downloads page, with progress, cancel and Pause all.
- **Play order:** phone first or online first, followed by the matcher.
- **Tips:** 10 one-time hints on real buttons, never during the bloom or first-run steps, with Skip all.
- **Api:** `prepare_track`, `preview_stream`, `recommended_download_limit_mb`, `play_order` / `set_play_order`, `StorageUsage.cache_bytes`, `PlaybackUpdateKind::TrackChanging`.

### Changed
- **Smart downloads are on by default**, switched on once for existing installs at 10 % of free space (2–32 GB). They no longer save whole recent playlists and albums.
- **Storage size** is typed or picked on a wheel; no slider.
- **Your year in music** plays clips for streamed songs too.

### Fixed
- **Other music apps:** Serene now asks Android for audio focus, pauses for good when another app takes it, and lets go of the media button, so car buttons reach the app that's playing.
- **Next / previous** show the new song at once; a pause during loading wins.
- **Tap to play** starts preparing the song on finger down.

### Fix rounds (10 Dec 2026, checked on the phone)
- **Album track lists:** an album opened from anywhere takes its songs, order and count from the official track list, used only when two of Deezer, iTunes and MusicBrainz agree (one source is used but logged as unconfirmed). The count at the top always matches the songs shown. Songs that also sit on a single now show on the album too, and a missing album cover is filled from the confirmed list.
- **No more lookup flood:** album track lists are fetched only when an album is opened or played, at most 2 at a time, with cool-downs. Counting downloads no longer opens albums.
- **Albums saved twice:** new songs join the existing album when the title matches and an artist is shared. The repair for albums already saved twice is held for a later release.
- **Home:** Albums and Artists shelves work, every mix gets its own cover, and one artist is no longer split in two.
- **Settings:** music sources on one page, settings search jumps to the matching row, the Last.fm key box is full width, the storage size is correct, and the update-source field is gone.
- **Playback:** Mono works, songs start at 0:00, and a downloaded song starts about 0.9 s after the tap.

## [0.3.0] (9 Dec 2026)

"Your year in music", in-app updates that work, the sign-in kept out of backups, and Now Playing and offline fixes. Checked by PC tests; the phone pass comes before release.

### Added
- **Your year in music:** the Recap rebuilt as a story you tap through, covering the last 12 months with no year in the title. Every card can be shared. Cards about a downloaded song play a short clip; streamed songs stay silent until the core can preview a song without touching the queue.

### Changed
- **Updates:** the app reads its real version, checks GitHub fresh at start and before downloading, goes straight to the newest release, and installs inside the app from Settings › About too.
- **Sign-in:** the session moved out of the database into `private/session.json`, which Android backup and device transfer skip. Older installs move it over once.
- **Releases:** raising `version:` in `app/pubspec.yaml` on main builds and publishes the release in one run. The build number comes from the pubspec.

### Fixed
- **Offline skips:** a song is no longer skipped when the phone says it's connected but the internet can't be reached. The player checks for the internet before it blames the song.
- **Now Playing:** "Up next" clears the buttons, the time line is spaced evenly, and "Playing from" names the real kind of source.

## [0.2.0] (8 Dec 2026)

Fix round 2, feature batches 1 and 2, the design refresh and two phone-checked fix rounds. Everything here was checked on the phone (Honor), by the phone pass or by the user, unless it says otherwise.

### Added
- **Streaming search:** songs on your phone show at once, and online results join below as each source answers, without moving the rows. A "Couldn't reach … · Try again" note shows when a source fails.
- **Home:** pins, On this day, mood and genre mixes, and Jump back in.
- **Library:** snooze songs for 30 days, 1–5 star ratings, smart playlists with a rules editor, Skip in this playlist, and Pin to Home.
- **Queue:** a Suggested preview after the queue, and repeat a song 2, 3 or 5 times.
- **Now Playing:** bookmarks for long tracks, word-by-word lyrics, a lyric preview under the cover, and a time-left toggle.
- **Listening history:** your real plays, with Remove from history, and real per-day bars in Stats.
- **Download marks:** song rows show queued, a percentage while downloading, then done.
- **App updates:** Serene checks GitHub releases once a day, shows an "Update available" card with the notes, and downloads and installs with one tap.
- **"Waiting for connection…"** shows when the network drops, instead of a raw error.
- **A message when no music source is installed,** with a button to add one.
- **Serene Dev:** test builds have their own name and an amber band on the icon, so they can't be mixed up with the real app.

### Changed
- **Start-up:** a cold start takes 0.69–0.87 s (release), down from 9.2 s (debug) this morning. Coming back to the app takes 0.12–0.19 s. Work that isn't needed for the first screen waits until Home has drawn.
- **The launch bloom** is Serene's signature. A cold start plays the full bloom with "Serene Music"; it always plays to the end and no longer fades the whole app.
- **Smoothness** on the release build: Calm, the ring drag, skipping and lyrics drop 0–0.8% of frames, down from 23–88% this morning.
- **Design system:** one set of motion, haptics, dialogs, messages and loading states across every screen. Hand-rolled toasts went from 29 to 0, haptics from 8 to 0 and curves from 12 to 1.
- **Big controls:** buttons, chips and rows are large and visible, and pop-ups are centred on screen, never bottom sheets.
- **Text:** button labels shrink to fit on one line and never get cut off. Song, album and playlist names scroll when they're too long, and stop scrolling while paused.
- **The bottom dock and mini player** always stay on screen.
- **The repeat button** shows its number inside the icon.
- **The notification's Stop button** is a thin outline square, matching the other icons.
- **The alarm** has one page with two rows of big day circles.
- **Tapping a song in Search** plays just that song.
- **Now Playing** goes fully idle when paused, which saves battery.

### Fixed
- **A network drop no longer skips the song.** The player waits, fetches a fresh stream link and carries on from the same spot. Music already loaded keeps playing.
- **Sync:** playlist covers now upload and come back on other phones. Painted covers sync as they are. A one-time full upload runs at the first sign-in, and nothing is ever deleted or overwritten with older data.
- **Artists** always open a page with their songs and albums, even for songs with no artist link.
- **Playlist covers:** a cover you set is always kept, and Spotify playlists show their songs' covers instead of plain discs.
- **Covers that fail to load** show a coloured stand-in instead of a blank disc.
- **Messages** now show on every tab, including the expired sign-in link message.
- **One swipe** closes Now Playing, including from the lyrics.
- **The song length** is no longer hidden under the play button.
- **Back on Home** leaves the app, and Back on other tabs goes to Home first.
- **Home shelves** no longer jump around after loading.
- **Raw errors** like "tcp: ffurl_read…" are never shown.
- **Calm** no longer stutters.
- **Sync on a second phone is faster and never stalls.** A first sync of 2,000 songs, 30 covers and 3,000 plays took 14.6–17.8 s on the test server and now takes 8.1 s. One bad row no longer freezes a list, nothing is sent twice at the first sign-in, covers move 4 at a time, and progress is kept if sync stops partway.
- **Screens refresh after sync** without restarting the app: Library, Home, playlists, Profile, Stats, Recap and Music sources.
- **Music sources come with you.** The server keeps only the links. A new phone downloads your switched-on sources from their repos as soon as sync starts, shows "Getting your sources…" meanwhile, and tries again later if a download fails.
- **Changes that can't sync** are kept and retried, and Settings shows "N changes waiting" instead of a green "synced".
- **Profile counts all your phones as one.** One listening total, one sync status in place of the device cards, and the same on Home, Stats and Recap. "Listening since December …" is now "Since Dec 2026" and no longer cut off.
- **Switch source labels** tell versions apart: covers, remixes, sped-up and extended versions are no longer called "Official audio" (with Serene DLP 0.3.1).

### Removed
- **Bottom sheets:** every pop-up is now a centred dialog.
- **Hide-on-scroll** for the bottom dock.
- **The second alarm page** that saved Sunday as Saturday.

## [0.1.0] (8 Dec 2026)

The first full build plus fix round 1, merged in Serenity-MIST/Serene-Music#1.

### Added
- **Core:** the Rust core with library, player, lyrics, song matching, sync and the plugin host.
- **Screens:** the Android app with Home, Search, Library, Now Playing, Calm, Profile, Settings, Stats and Recap, downloads, alarm, sleep timer and car mode.
- **Plugins:** the plugin SDK, the bundled metadata plugins, and Serene DLP for YouTube Music playback.
- **Better picks:** ListenBrainz with no key needed, and Last.fm with your own key.
- **Sign-in:** forgot password, email-link sign-in, and a tappable Profile card with a sign-in panel.
- **Other versions in Search:** remixes, live, slowed and instrumental.
- **Library tools:** editing song, album and artist info, credits, playlist covers from a photo, and playlist folders.
- **Music folders:** Android's folder picker and the permission prompt.
- **Covers:** real covers, saved on the phone so they show offline.
- **Launch:** the launch bloom animation and the blossom app icon.

### Changed
- **Supabase is hidden from users;** sync is built in from `.env`.
- **Home** builds its mixes, Recently played and This week from your plays, and refreshes live.
- **Song start** went from 10–24 s down to about 1–2.5 s.
- **Colours** now come from the design tokens everywhere.
- **Rows** are at least 48 dp tall.

### Fixed
- **Seeking:** drag the ring to seek, and lyrics scroll by finger.
- **Calm with lyrics** no longer animates oddly.
- **Artist taps** open the artist page from songs, the mini player and Now Playing.
- **Add to playlist** is easy to find.
- **Sync errors** show plain messages instead of raw core errors.
- **Weekly backups** no longer spins forever.
- **Live songs** no longer get the studio version's lyrics.
