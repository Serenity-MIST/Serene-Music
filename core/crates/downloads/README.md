# downloads

Manual and smart downloads with per-device rules (network, data cap, recent window, storage limit, charging), plus local music files. Build steps A10 and A12.

Two public types:

| Type | Implements | Constructor |
|---|---|---|
| `DownloadManager` | `Downloads` | `DownloadManager::new(device_store, library, matcher, download_dir) -> Arc<Self>` |
| `local_files::LocalScanner` (also `serene_downloads::LocalScanner`) | `LocalFiles` | `LocalScanner::new(library, device_store) -> Arc<Self>` |

`device_store: Arc<dyn DeviceStore>`, `library: Arc<dyn LibraryStore>`, `matcher: Arc<dyn Matcher>`, `download_dir: PathBuf` (absolute; the app's private files folder; created on the first download).

## Downloads

- Files: `<download_dir>/<track_id>.<ext>`. `ext` comes from the stream's `StreamFormat`, else the response `content-type`, else `bin`. Partial data lives in `<download_dir>/<track_id>.part` (same name whatever the format).
- Rows go through `DeviceStore::upsert_download`. Nothing is synced.
- The app reports network and charging with `set_conditions`. Until it does, the network is `None` and nothing downloads.
- Own reqwest client (rustls, no gzip so byte ranges stay exact).

### Rules

- Manual downloads: allowed on Wi-Fi/Other. On mobile data only if `rules.network == Any` or the item has `allow_mobile`. `download_tracks(.., false)` on mobile with Wi-Fi-only rules queues nothing and returns `needs_mobile_confirmation`. Confirmed items remember `allow_mobile` in the row.
- Mobile data cap (`monthly_mobile_cap_mb`): bytes downloaded on mobile are added to `DeviceStore::add_mobile_usage` (month "YYYY-MM", UTC) as they arrive. At the cap, everything on mobile stops with status `WaitingWifi` (a running download keeps its partial file).
- Smart downloads also need `rules.enabled`, wait while not charging when `only_while_charging`, and never use mobile data unless `network == Any`.
- A manual request for an existing smart download makes it manual (a finished one is counted in `already_downloaded`). A failed one is reset and queued again.
- Albums and playlists expand through `LibraryStore::album_tracks` / `playlist_items`. Songs that are local files count as already on the device.

### Queue

`process_queue` runs one worker at a time (a second call returns straight away). It takes `Queued` and `WaitingWifi` items, manual before smart, oldest requested first. For each: check conditions, `Matcher::resolve(track, rules.quality)`, download with the stream's headers, resume with `Range: bytes=N-` (206 appends, 200 restarts from 0, 416 restarts), emit throttled `Progress`, rename `.part` to the final file, write tags, set `Done`. Every item is tried at most once per call. After each finished download eviction runs.

Failures add 1 to `attempts` and set `last_error`. After 3 attempts the status is `Failed` (and a `Failed` event is sent); before that it goes back to `Queued` for the next call. `pause_all` stops the worker between chunks and sets Queued/Downloading/WaitingWifi to `Paused`; `resume_all` sets `Paused` back to `Queued`. `cancel` stops the worker if needed, deletes the partial file and the row. `remove` deletes the file and the row and sends `Removed`.

### Tags and covers

After a download: title, artist (`artist_display`), album, track and disc number, year, ISRC, and the cover from `track.artwork_url` (lofty). A failed cover or tag write is logged and ignored; the file is still `Done`. `bytes_total` is the size after tagging.

### Smart pass

`run_smart_pass`: if rules are off it reports `blocked_reason = "smart downloads off"` and removes nothing. If conditions block smart downloads (no network, waiting for Wi-Fi, not charging, mobile cap) it reports the reason and does nothing else.

Wanted songs in priority order: recent playlists (from `recently_played(200)`, played within `recent_days`), recent albums, liked songs, daily mixes (each if enabled). `smart_reason` is `playlist:<id>`, `album:<id>`, `liked` or `mix:<id>`. Hidden songs and local files are skipped. Missing songs are queued as smart, unless they obviously won't fit: the pass estimates the total with the average finished file (8 MB when there is none) and stops queuing when the estimate passes `storage_limit_mb`. Smart songs no longer wanted that are only queued, waiting or failed are dropped.

### Eviction

Total = finished manual + smart bytes. While over `storage_limit_mb`:

1. smart songs no longer wanted, oldest first;
2. wanted smart songs, oldest played first (`last_played_at`, else `completed_at`).

Manual downloads are never removed. The check that runs after each download doesn't know the wanted set, so it just removes the oldest played smart songs.

### Not done

Nothing watches the network on its own: the app calls `set_conditions`, `run_smart_pass` and `process_queue` (for example from a periodic job).

## Local files (`local_files`)

- `add_folder` needs an existing directory. `scan(path)` walks each folder (symlinks not followed) for mp3, m4a, flac, ogg, opus, wav (any letter case).
- Files with the same size and mtime as their `local_files` row are skipped. New or changed files are read with lofty (tags, duration, cover present). Title falls back to the file name, artist to "Unknown artist".
- Artist: `find_artist_by_name`, else new. Album: same title (normalised) among the album artist's albums, else new. Song: `is_local = true`, keeps the id already in the file's row when updating. Linked with `link_provider("local", ref = file path, Manual)`, then `upsert_local_file`.
- Files that vanished: `remove_local_file` (the song stays). If the folder can't be listed (missing, unmounted), nothing is removed and an error is reported.
- Unreadable files go in `ScanReport.errors`; the scan carries on. `set_folder_scanned` after each folder.
- `local_path` gives the `file://` URL from `DeviceStore::local_file_for_track`.

## Tests

`cargo test -p serene-downloads` (all offline; wiremock serves audio, a small matcher points at it, tagged files are generated with lofty):

- `tests/downloads.rs`: manual download with tags/cover/header check, cover and tag failures not fatal, Range resume, server ignoring Range, Wi-Fi-only confirmation, mobile counting and cap to `WaitingWifi`, charging and mobile rules for smart, manual before smart and upgrade, album/playlist expansion, retries to `Failed`, pause/resume (also mid-download), cancel, remove, single worker, `mark_played`, free space.
- `tests/smart.rs`: recent set stays within the storage limit, oldest-played eviction, no-longer-wanted first, manual never removed, smart off, dropping unwanted queued songs, recent window, hidden/local skipped, reasons for albums/liked/mixes.
- `tests/local_files.rs`: scan adds songs, skip unchanged, update, delete, unreadable file, untagged file, missing folder.

Not tested here: real network, Android paths, very large files, `m4a`/`flac`/`ogg` tag writing (only MP3 files are generated).
