# Wave 3: what the Flutter UI can call

Made by a read-only scout on 7 Dec 2026 from `app/lib/core/**` and `app/lib/core/bridge/generated/*.dart`. All bridge functions are top-level Dart functions re-exported by `app/lib/core/bridge/bridge.dart`. Check the real signature in the generated file before using one.

## Shared
- `startSereneCore()` (`app/lib/core/start_core.dart`) runs before anything. `runStartup(ProviderContainer)` (`state/startup.dart`) restores audio settings and resumes.
- Riverpod providers exist only for the player, queue, sleep timer, audio settings, private session and network conditions. Screens call bridge functions directly for everything else. Wrap them in your own providers inside your own folder.

## 1. Browse
- **Search:** `search(text, kinds, limit)` (online, grouped), `searchOffline(text, limit)` (device only, offline).
- **Home:** `homeMixes()`, `dailyMixes(force)`, `topSongsMix(year)`, `onRepeatMix()`, `releaseRadarMix()`, `refreshMixes()`, `getMix(mixId)`, `recentlyPlayed(limit)` returning `RecentItem`.
- **Library:**
  - `libraryView(sort, filter)` (pinned + items)
  - `pins()`, `pinItem`/`unpinItem`
  - `folders()`, `createFolder`/`renameFolder`/`moveFolder`/`deleteFolder`
  - `followedArtists()`
- **Likes:** `likeTrack`, `unlikeTrack`, `isTrackLiked`, `likedTracks(limit, offset)`, `likedCount()`.
- **Playlists:**
  - `playlists()`, `getPlaylist`, `createPlaylist(name, folderId?)`, `updatePlaylist(id, PlaylistPatch)`, `deletePlaylist`
  - `playlistItems`, `addToPlaylist(id, trackIds, InsertAt)`, `removePlaylistItems(itemIds)`, `movePlaylistItem`, `movePlaylist`
  - `remotePlaylist(pluginId, providerRef)`, `saveRemotePlaylist`
  - `importPlaylist(url)`, which streams `ImportEvent` (Wave 4)
- **Detail pages:**
  - `albumPage(albumId)` returns `AlbumPage{album, tracks, saved}`; `saveAlbum`/`unsaveAlbum`
  - `artistPage(artistId)` returns `ArtistPage{artist, topTracks, albums, similar, following}`; `followArtist`/`unfollowArtist`
  - `getTrack`, `enrichTrack`, `relatedTracks`
- **Offline and downloads:**
  - `isDownloaded(trackId)` is the only per-track offline check
  - `listDownloads(status?)`, `downloadEvents()` (stream)
  - `downloadTracks(trackIds, allowMobile)`, `downloadAlbum`, `downloadPlaylist`, which return `DownloadRequestOutcome{queued, alreadyDownloaded, needsMobileConfirmation}`
  - `removeDownload`, `cancelDownload`, `pauseDownloads`/`resumeDownloads`, `storageUsage()`
- **Online/offline:** nothing in the core reports it. Use `networkKindFrom` in `app/lib/core/state/conditions.dart` (connectivity). Offline playable means downloaded or local (`Track.isLocal`). There's no bulk check: use one `listDownloads()` call and make a set of track ids.
- **Local files:** `localFolders()`, `addLocalFolder(path)`, `removeLocalFolder`, `scanLocalFolders(path?)`.

## 2. Playing
- **Player state:**
  - `playerSnapshotProvider` gives `PlayerSnapshot{track, queue, position, duration, playing, buffering, preloadedTrackId, sleepRemaining, sleepFading, sleepEndOfTrack, lastError, volume}`
  - `serenePlayerProvider` gives `SerenePlayer` with `play/pause/playPause/seek/next/previous/skipTo/stop/setUserVolume`
- **Start playback:**
  - `playTracks(trackIds, startIndex, context?, shuffle)`
  - `playContext(contextType, contextId, startTrackId?, shuffle)` for an album, playlist, artist, liked songs or a mix
  - `startRadio(seedKind, seedId)`
- **Queue:**
  - `queueView(limit)` returns `QueueView{state, current, upcoming}`
  - `playNext(trackIds)`, `addToQueue(trackIds)`, `removeFromQueue(uid)`, `moveInQueue(uid, toIndex)`, `clearUpcoming()`
  - `skipNext()`, `skipPrevious(positionMs)`, `skipTo(index)`, `setShuffle(on_)`, `setRepeat(mode)`
  - `currentQueueProvider`, `queueControllerProvider` (`QueueController`)
- **Lyrics:**
  - `lyricsForTrack(trackId)` returns `Lyrics{synced: List<LrcLine{startMs,text}>, plain, instrumental}`
  - `lyricsLineAt(lines, positionMs)` is synchronous: call it per tick
  - There's no provider.
- **Switch source:** `streamCandidates(trackId)` returns a `List<StreamCandidate{pluginId, sourceRef, title, artistDisplay, albumTitle, durationMs, score, label, picked}>`. Then `pickStream(trackId, pluginId, sourceRef)` and `clearStreamPick(trackId)`.
- **Sleep timer:** `sleepTimerStateProvider`, `sleepTimerControllerProvider.start(min, fadeSeconds:)/endOfTrack()/cancel()`.
- **Audio settings:** `audioSettingsProvider` (wifi/mobile/download quality, dataSaver, normalisation, mono, balance).
- **Car mode:** the core has nothing for it. Build it as a pure UI mode: big controls over the same player providers.

## 3. Settings and you
- **Settings:** `getSetting(key)`/`setSetting(key, valueJson)` (synced), `getDeviceSetting`/`setDeviceSetting` (device only), `allSettings()`.
- **Stats:**
  - `statsSummary(StatsPeriod)` is the whole screen in one call
  - also `listeningTotals`, `topTracks/Artists/Albums/Genres(period, limit)`, `listeningStreaks()`, `listeningHeatmap(period)` (168 values), `formatListeningTime(ms)`
  - `StatsPeriod` is built from `StatsPeriodKind` (today, thisWeek, thisMonth, thisYear, year, allTime, custom)
- **Recap:** `yearRecap(year)`.
- **Sources:**
  - repos: `addRepo(url)`, `removeRepo`, `listRepos()`, `refreshRepos()`
  - plugins: `availablePlugins()`, `installPlugin(repoUrl, pluginId)`, `updatePlugin`, `updateAllPlugins()`, `uninstallPlugin`, `installedPlugins()`, `setPluginEnabled`
  - plugin settings: `pluginSettings(pluginId)`, `setPluginSetting(pluginId, key, SettingValue)`
  - priority and health: `sourceOrder()`/`setSourceOrder(ids)`, `sourceHealth()`, `pluginLogs(pluginId, limit)`, `providerPriority()`/`setProviderPriority`
- **Sync:**
  - set-up: `configureSync(url, anonKey)`, `syncConfig()`, `syncQrPayload()`/`applySyncQrPayload`
  - account: `signIn(email, password)`/`signUp`/`signOut`/`authSession()`
  - run: `startSync`/`stopSync`/`syncNow()`
  - status: `syncStatus()`, `syncEvents()` stream
  - backups: `snapshotNow()`, `snapshots()`, `restoreSnapshot(id)`, `exportBackup(path)`, `importBackup(path)`, `restoreEverything()`
  - `signInAnonymously()` is for tests only. The UI uses email sign-in, and no test types a real password.
- **Passphrase:** `secretsSetUp()`, `setUpSecrets(passphrase)` (8+ characters), `unlockSecrets`, `lockSecrets`, `secretsUnlocked()`, `changePassphrase`.
- **Hidden:** `hiddenItems()` returns `HiddenItem{entityType, entityId, display, hiddenAt}`. Also `hideItem`/`unhideItem(entityType, entityId)` and `isTrackHidden`.
- **Private session:** `privateSessionProvider` (`.set(bool)`).
- **Downloads rules:** `downloadRules()`/`setDownloadRules(DownloadRules)`, `runSmartDownloads()`, `storageUsage()`. The managed list is `listDownloads()` with origin smart or manual.

## Model fields worth knowing
- **Library and catalog:**
  - `Track{id, title, artists, artistDisplay, albumId, albumTitle, durationMs, explicit, artworkUrl, isLocal, …}`
  - `Album{id, title, artistDisplay, albumType, releaseDate, artworkUrl, trackCount}`
  - `Artist{id, name, artworkUrl, genres, bio}`
  - `Playlist{id, folderId, name, description, coverUrl, trackCount, totalDurationMs, importSourceUrl}`
  - `PlaylistItem{id, playlistId, track, addedAt}`
  - `Mix{id, kind, title, subtitle, artworkUrls, tracks, albums}`
  - `LibraryEntry{kind, count, playlist, folder, album, artist, addedAt}`
- **Downloads:**
  - `DownloadItem{trackId, origin, smartReason, status, bytesTotal, bytesDone, …}`
  - `DownloadRules{enabled, network, monthlyMobileCapMb, includeRecentPlaylists, includeRecentAlbums, includeLiked, includeDailyMixes, recentDays, storageLimitMb, onlyWhileCharging, quality}`
  - `StorageUsage{manualBytes, smartBytes, limitBytes, files, mobileBytesThisMonth}`
- **Stats:** `StatsSummary{period, totals, topTracks, topArtists, topAlbums, topGenres, streaks, heatmap}`, `YearRecap{…, minutesPerMonth}`.
- **Sources:** `InstalledPlugin{id, name, version, kinds, enabled, sourceRank, repoUrl}`, `SourceHealth{pluginId, status, successRate, avgMs, lastError}`.
- **Sync:** `SyncStatus{phase, pendingChanges, lastSyncedAt, lastError, signedInAs}`.

## Known gaps (don't invent core functions; note them in `CONTRACT-CHANGES.md` if you need them)
1. There's no car-mode core support. It's UI only.
2. There's no online/offline flag from the core. Use connectivity in Dart.
3. There's no album/playlist download progress total. Work it out from `downloadEvents`/`listDownloads`.
4. There's no playlist cover image upload.
