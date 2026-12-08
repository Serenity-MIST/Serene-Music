# Setting keys for the Settings rebuild (Settings and you)

Collected from each chat for feature batch 1. All device settings unless noted.
Values are JSON unless noted otherwise.

## Core and data (via setDeviceSetting; string values)
- `keep_playing_similar`: 'true' / 'false'. Off only for false or 'false'. (#16, #67)
- `play_count_rule`: 'seconds:N' or 'percent:N', default 'seconds:30'. Choices 10 s, 30 s, 50 %, 'percent:90'. (#54)
- `resume_on_connect`: 'true' / 'false', default 'false'. (#61)

### Read by the player now (8 Dec): resume_on_connect, pause_on_call, pause_on_volume_zero (app volume only), duck_on_notification, skip_silence (start of song only), fade_ms, notif_like_button, lockscreen_cover_blur. After setting one, call SerenePlayer.reloadPrefs() via serenePlayerProvider.

### Core batch 1 (planned; strings via setDeviceSetting; Core confirms when read)
- Playback: `pause_on_call` default true, `pause_on_volume_zero` default false, `duck_on_notification` default true (#62); `skip_silence` default false (#63); `fade_ms` 0/150/300/500, default 0 (#64). "When the queue ends" (#47) = `keep_playing_similar`.
- Library and files: `min_local_file_seconds` default 30 (#24); `split_feat_artists` default true (#23).
- Listening history: `play_count_rule` (#54); import history (#68) = call `importListeningHistory({path})` with a Spotify or Google Takeout JSON file; backup with play counts (#70) is automatic in export, so no key (just say so on the page).
- Notifications: quiet downloads (#79) is grouped by Core; no key unless Core says.
- Recap: `listeningAge({year})` (#56), `genresExplored({year})` (#58).

## Playing (api.getDeviceSetting / setDeviceSetting, JSON values)
- `sleep_fade_seconds`: int, default 30.
- `lyrics_preview`: bool, default true. Small lyric preview under the Now Playing cover. (#42)
- `lyrics_high_contrast`: bool, default false. Plain high-contrast lyrics over Calm. (#92)
- `lyrics_offsets`: JSON map trackId -> ms, default {}. Reset = write {}. Show the count of songs with an offset. (#43)
- `notif_like_button`: bool, default true. (#72)
- `lockscreen_cover_blur`: bool, default false. (#77)

## Browse (device settings)
- `search.tapPlays`: 'song' (default) / 'album' / 'artist'. Library and files. (#11)
- `home.shelves`: JSON list of {id, hidden}; edited on Home itself. Look and feel gets "Reset Home layout", which writes '[]' (pending Browse's confirmation). (#6)

## Batch 2 settings (keys to come from their owners)
- Vibration (#171): `haptics_enabled` (ours), sets SereneHaptics.enabled.
- `lyrics_blur_cover` bool default false (#141), Lyrics page, "Ambience" / "Blurred cover".
- `cover_spin` bool default false (#139), Look and feel.
- `np_time_left` bool default false (#133), Playback (also toggled by tapping the time).

## Still to come
- Core: pause rules (#62), skip silence (#63), fade on play/pause (#64), queue end (#47), ignore short files (#24), split feat. (#23), backup with play counts (#70), quiet downloads notification (#79).
- Browse: what tapping a search result plays (#11), search result types (#14).
- Design: mini player glow (#36), haptics (#80), follow "remove animations" (#86).
