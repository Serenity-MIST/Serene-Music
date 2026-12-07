# Serene icons

Exact inline SVGs from `design/handoff/serene-design` (mobile mockups, concept video, settings video). 90 files. Use them through `SereneIcon(SereneIcons.<name>)` in `app/lib/design/icons.dart`. Every file is 24x24 (one is 24x22) with stroke `currentColor`, width 2.2, round caps and joins; the few that differ keep the override on the file. Fixed colours that only existed because the icon sat on an ink or amber chip (pause, play, skip, heart, now playing bars) were turned into `currentColor`, so pass the colour you want.

Needs `- assets/icons/` under `flutter: assets:` in `app/pubspec.yaml`.

## Name, mockup files, Material icon it replaces

| Icon | Mockup files | Replaces (Material) | Where in the mockup |
|---|---|---|---|
| `search` | m/01-library-profile.html, m/03-pages-stats.html, m/04-tools-states.html, m/05-home-offline.html, concept/search.html, settings/profile.html, settings/settings.html | `Icons.search_rounded`, `Icons.search` | Bottom nav Search tab, search fields |
| `plus` | m/01-library-profile.html, m/02-settings.html, m/03-pages-stats.html, m/04-tools-states.html, m/05-home-offline.html, settings/sources.html | `Icons.add_rounded` | Add buttons (library header, sources, key rows) |
| `heart_cover` | m/01-library-profile.html, m/05-home-offline.html, concept/home.html | `Icons.favorite_rounded` | Large cream heart on the Liked Songs cover (24x22 box) |
| `sort` | m/01-library-profile.html, m/04-tools-states.html, settings/downloads.html | `Icons.swap_vert_rounded` | Sort control next to the Recent label |
| `view_list` | m/01-library-profile.html | `Icons.view_list` | List/grid toggle, list view |
| `view_grid` | m/01-library-profile.html | `Icons.grid_view` | List/grid toggle, grid view |
| `download` | m/01-library-profile.html, m/02-settings.html, settings/downloads.html, settings/playback.html, settings/settings.html | `Icons.download_rounded`, `Icons.file_download_outlined`, `Icons.download_outlined` | Downloads settings, downloaded songs rows |
| `downloaded_arrow` | m/01-library-profile.html | `Icons.download_done_rounded` | Downloaded-song badge on playlist rows (stroke 2.6) |
| `downloaded_arrow_bold` | m/05-home-offline.html | `Icons.arrow_downward_rounded` | Downloaded badge on the offline home (CSS data-URI mark, stroke 3.2) |
| `folder` | m/01-library-profile.html, m/03-pages-stats.html, m/04-tools-states.html | `Icons.folder_outlined`, `Icons.folder_open_rounded` | Folders in the library, move to folder, play files on this phone |
| `pause` | m/01-library-profile.html, m/03-pages-stats.html, m/04-tools-states.html, m/05-home-offline.html, concept/album.html, concept/finale.html, concept/open.html, settings/profile.html | `Icons.pause_rounded`, `Icons.pause_outlined`, `Icons.pause` | Mini player and expanded player pause (was fixed #0B0D10) |
| `home` | m/01-library-profile.html, m/03-pages-stats.html, m/04-tools-states.html, settings/profile.html | `Icons.home_outlined` | Bottom nav Home tab |
| `library` | m/01-library-profile.html, m/03-pages-stats.html, m/04-tools-states.html, settings/profile.html | `Icons.library_music_outlined` | Bottom nav Library tab |
| `profile` | m/01-library-profile.html, m/03-pages-stats.html, m/04-tools-states.html, settings/profile.html | `Icons.person_outline_rounded`, `Icons.person_rounded` | Bottom nav Profile tab, profile avatar |
| `settings` | m/01-library-profile.html, settings/profile.html | `Icons.settings_outlined` | Settings row for this phone |
| `phone` | m/01-library-profile.html, m/02-settings.html, settings/profile.html, settings/yourdata.html | `Icons.smartphone_rounded` | This phone (sync devices) |
| `desktop` | m/01-library-profile.html, settings/profile.html | `Icons.desktop_windows_outlined` | PC device (sync devices) |
| `bar_chart` | m/01-library-profile.html, settings/profile.html | `Icons.bar_chart_rounded` | Stats row in Profile |
| `chevron_right` | m/01-library-profile.html, m/02-settings.html, m/03-pages-stats.html, settings/downloads.html, settings/playback.html, settings/profile.html, settings/settings.html, settings/sources.html, settings/yourdata.html | `Icons.chevron_right_rounded` | Row chevrons in lists and settings |
| `star` | m/01-library-profile.html, settings/profile.html | `Icons.star_outline_rounded` | Star (Stats / favourites) |
| `back` | m/01-library-profile.html, m/02-settings.html, m/03-pages-stats.html, m/04-tools-states.html, m/05-home-offline.html, concept/album.html, settings/downloads.html, settings/playback.html, settings/settings.html, settings/sources.html, settings/yourdata.html | `Icons.chevron_left_rounded` | Back button (chevron left) on every pushed screen |
| `play_outline` | m/01-library-profile.html, settings/settings.html | `Icons.play_arrow_outlined` | Playback section icon in Settings (outlined triangle) |
| `play` | m/03-pages-stats.html, m/05-home-offline.html, concept/album.html | `Icons.play_arrow_rounded`, `Icons.play_arrow` | Play and mini player play (was fixed #0B0D10) |
| `crosshair` | m/01-library-profile.html, settings/settings.html | `Icons.my_location_outlined` | Music sources row in Settings |
| `sync` | m/01-library-profile.html, m/02-settings.html, settings/settings.html, settings/sources.html, settings/yourdata.html | `Icons.sync_rounded`, `Icons.sync_alt_rounded`, `Icons.swap_horiz_rounded` | Your data / sync row |
| `wifi` | m/02-settings.html, settings/playback.html | `Icons.wifi` | Wi-Fi quality row |
| `signal_bars` | m/02-settings.html, settings/playback.html | `Icons.signal_cellular_alt` | Mobile data quality row |
| `radio_waves` | m/02-settings.html, settings/playback.html | `Icons.sensors` | Smart radio when the queue ends |
| `moon` | m/02-settings.html, settings/playback.html | `Icons.bedtime_outlined` | Sleep timer |
| `steering_wheel` | m/02-settings.html, settings/playback.html | `Icons.directions_car_outlined` | Car mode setting row |
| `sparkles` | m/02-settings.html, settings/downloads.html | `Icons.auto_fix_high_rounded` | Smart downloads |
| `bolt` | m/02-settings.html, settings/downloads.html | `Icons.bolt_outlined`, `Icons.battery_charging_full_outlined` | Only while charging |
| `link` | m/02-settings.html, settings/sources.html | `Icons.link_rounded` | Add source from repo URL |
| `layers` | m/02-settings.html, settings/sources.html | `Icons.layers_outlined` | Provider priority |
| `share_nodes` | m/02-settings.html, settings/sources.html | `Icons.share` | Last.fm / better picks connection |
| `globe` | m/02-settings.html, settings/sources.html | `Icons.public` | ListenBrainz / open picks |
| `alert_circle` | m/02-settings.html, settings/sources.html | `Icons.error_outline` | Optional/Spotify notice (circle with !) |
| `import_tray` | m/02-settings.html, settings/sources.html | `Icons.system_update_outlined` | Import playlists |
| `eye_off` | m/02-settings.html, settings/yourdata.html | `Icons.visibility_off_outlined` | Private session |
| `block` | m/02-settings.html, m/03-pages-stats.html, settings/yourdata.html | `Icons.block_rounded` | Hidden songs and artists, do not play this artist |
| `document` | m/02-settings.html, settings/yourdata.html | `Icons.bug_report_outlined` | Crash log |
| `info` | m/02-settings.html, settings/yourdata.html | `Icons.info_outline_rounded` | About Serene, hint circles |
| `lock` | m/02-settings.html, settings/yourdata.html | `Icons.lock_outline_rounded`, `Icons.lock_open_outlined`, `Icons.key_outlined` | Local-only data / key stored on this phone |
| `drag_handle` | m/02-settings.html, settings/sources.html | `Icons.drag_handle_rounded` | Provider priority drag handle (three lines) |
| `edit` | m/02-settings.html, m/03-pages-stats.html, settings/sources.html | `Icons.edit_outlined` | Edit playlist / edit a song |
| `database` | m/02-settings.html, settings/yourdata.html | `Icons.storage_outlined` | Supabase project row |
| `clock` | m/02-settings.html, m/04-tools-states.html, settings/yourdata.html | `Icons.history_rounded` | Weekly backups, history |
| `upload` | m/02-settings.html, settings/yourdata.html | `Icons.file_upload_outlined` | Export backup file |
| `scan` | m/02-settings.html, settings/yourdata.html | `Icons.qr_code_2_rounded` | Show QR for a new device (concentric dashed rings) |
| `check` | m/02-settings.html | `Icons.check_rounded` | Done tick in restore steps (stroke 2.2 / 2.8) |
| `refresh` | m/02-settings.html, m/04-tools-states.html | `Icons.refresh_rounded` | Try again / restore everything (stroke 2.2 / 2.6) |
| `more_horizontal` | m/03-pages-stats.html, m/05-home-offline.html | `Icons.more_horiz_rounded` | More menu on song rows (filled dots) |
| `more_vertical` | concept/open.html | `Icons.more_vert` | More menu in the now playing header (filled dots, vertical) |
| `shuffle` | m/03-pages-stats.html, m/05-home-offline.html, concept/album.html, concept/finale.html, concept/open.html | `Icons.shuffle_rounded`, `Icons.shuffle` | Shuffle button and player control |
| `user_add` | m/03-pages-stats.html | `Icons.person_add_alt_rounded` | Follow artist |
| `now_playing_bars` | m/03-pages-stats.html, m/05-home-offline.html | `Icons.equalizer` | Now playing indicator bars (was fixed amber, stroke 3) |
| `download_alt` | m/03-pages-stats.html, concept/album.html | `Icons.download_rounded` | Album download button (shaft starts at y=4) |
| `eye_off_alt` | m/03-pages-stats.html | `Icons.visibility_off_outlined` | Hidden row marker (slash runs bottom left to top right) |
| `close` | m/03-pages-stats.html, m/04-tools-states.html, m/05-home-offline.html | `Icons.close_rounded` | Close / exit / cancel |
| `camera` | m/03-pages-stats.html | `Icons.add_a_photo_outlined`, `Icons.image_outlined` | Change cover photo |
| `drag_handle_2` | m/03-pages-stats.html | `Icons.drag_handle_rounded` | Reorder handle on playlist rows (two lines) |
| `minus_small` | m/03-pages-stats.html | `Icons.remove_rounded`, `Icons.remove_circle_outline_rounded` | Remove from playlist (short minus) |
| `repeat` | m/03-pages-stats.html | `Icons.repeat_rounded`, `Icons.repeat`, `Icons.repeat_on` | Repeat all |
| `repeat_one` | m/03-pages-stats.html | `Icons.repeat_one_rounded`, `Icons.repeat_one_on` | Repeat one |
| `repeat_alt` | concept/finale.html, concept/open.html | `Icons.repeat_rounded` | Repeat in the concept video (rounded arcs, three paths) |
| `queue_next` | m/03-pages-stats.html | `Icons.queue_music_rounded` | Play next confirmation / queue row |
| `music_note` | m/03-pages-stats.html | `Icons.music_note_rounded` | Top genre in Stats, songs |
| `music_note_alt` | m/04-tools-states.html | `Icons.music_note_rounded` | Search result rows for songs (wider note) |
| `share` | m/03-pages-stats.html | `Icons.ios_share_rounded` | Share as image (Recap) |
| `trash` | m/04-tools-states.html, settings/downloads.html | `Icons.delete_outline` | Remove all smart downloads, delete |
| `check_circle` | m/04-tools-states.html, settings/downloads.html | `Icons.check_circle_outline` | Downloaded songs done mark |
| `minus` | m/04-tools-states.html, settings/downloads.html | `Icons.remove_rounded` | Download row pending / remove (long minus) |
| `arrow_down` | m/04-tools-states.html, settings/downloads.html | `Icons.arrow_downward_rounded` | Downloading rows (stroke 3) |
| `car` | m/04-tools-states.html | `Icons.directions_car_outlined` | Car mode screen mark |
| `skip_previous` | m/04-tools-states.html, concept/finale.html, concept/open.html | `Icons.skip_previous_rounded`, `Icons.skip_previous` | Skip previous (was fixed cream fill) |
| `skip_next` | m/04-tools-states.html, concept/finale.html, concept/open.html | `Icons.skip_next_rounded`, `Icons.skip_next` | Skip next (was fixed cream fill) |
| `heart` | concept/album.html | `Icons.favorite_border_rounded` | Like button, not liked |
| `heart_filled` | m/04-tools-states.html, concept/finale.html, concept/open.html | `Icons.favorite_rounded` | Like button, liked (was fixed amber fill) |
| `mix` | m/04-tools-states.html | `Icons.album_outlined` | Daily mix |
| `chevron_down` | m/04-tools-states.html, concept/finale.html, concept/open.html | `Icons.keyboard_arrow_down_rounded` | Collapse player / dropdown |
| `waveform` | m/04-tools-states.html | `Icons.graphic_eq` | Fade out / audio fades |
| `fade_in` | m/04-tools-states.html | none | Fade in (triangle wedge) |
| `volume` | m/04-tools-states.html | `Icons.volume_up` | Volume row |
| `check_bold` | m/04-tools-states.html | `Icons.check_rounded` | Selected quality tick (stroke 3) |
| `bookmark` | m/04-tools-states.html | `Icons.bookmark_border_rounded` | Remembered choice note |
| `disc` | m/04-tools-states.html | `Icons.album_outlined` | Album load error (disc) |
| `cloud_off` | m/05-home-offline.html | `Icons.cloud_off_rounded` | Offline banner |
| `lyrics` | concept/finale.html, concept/open.html | `Icons.lyrics_outlined` | Lyrics chip in the expanded player |
| `calm_wave` | concept/finale.html, concept/open.html | `Icons.spa_outlined` | Calm mode chip |
| `queue_add` | concept/finale.html, concept/open.html | `Icons.playlist_add_rounded`, `Icons.playlist_add` | Queue chip in the expanded player |

Mockup file prefixes: m/ = `mobile/`, concept/ = `concept-video/compositions/`, settings/ = `settings-video/compositions/`.

## Same look, different markup (both kept)

- `play` (filled, ink button) vs `play_outline` (Settings row, outlined) 
- `download` (shaft from y=3, tray at y=20) vs `download_alt` (shaft from y=4) vs `import_tray` vs `downloaded_arrow` / `downloaded_arrow_bold` / `arrow_down` (badge arrows, thicker strokes)
- `upload` vs `share` (tray 14 vs 13 high), `drag_handle` vs `drag_handle_2`, `minus` vs `minus_small`
- `eye_off` vs `eye_off_alt` (slash direction), `music_note` vs `music_note_alt`, `repeat` vs `repeat_alt` (concept video version)
- `check` and `refresh` appear at stroke 2.2 and 2.6/2.8 in the mockups; stored at 2.2.

## No mockup icon

Material icons in use in `app/lib` that have no equivalent in the mockups (keep Material or ask design):

- `Icons.copy_rounded`
- `Icons.create_new_folder_outlined` (closest: `folder` plus `plus`, not drawn together in the mockups)
- `Icons.logout_rounded`
- `Icons.push_pin_outlined`, `Icons.push_pin_rounded`
- `Icons.sd_storage_outlined`

Also note: some right-hand Material names above (`wifi`, `public`, `error_outline`, `equalizer`, `graphic_eq`, `volume_up`, `delete_outline`, `check_circle_outline`, `more_vert`, `view_list`, `grid_view`, `sensors`, `signal_cellular_alt`, `file_upload_outlined`, `share`) are the closest matches for mockup icons the app does not use yet, so no replacement is needed today.
