# Playing, round 2 + batches 1/2: handover (usage limit hit, 8 Dec 2026)

## Done (code, tests pass per builder; NOT yet on phone)
- #9 cover flight decode fix (FlightCover, fixed-size decode, precache); #10 Switch source labels + playing tick + "Your choice"; sleep fade text.
- Batch 1: haptic ring tick, Up next peek, sleep by songs / end of song / countdown / +5, queue buttons + swipe-undo + Save as playlist + Suggested group (QueueOrigin.radio), lyrics share card, timing offsets, high contrast, preview under cover, line states, word-by-word, bookmarks, sleep chip, heart follows likesChangedProvider, cover swipe skip + long-press actions, widgets 73-75 + QS tile 76 (home_widget ^0.10.0 in pubspec; 4 manifest entries: NowPlayingWidget, ShortcutWidget, PinsWidget receivers, PlayTileService).
- Motion pass done in: parts.dart (SmoothRing, ModeToggle, FlightCover.forTrack, SereneHaptics), calm (ambience behind blobs), icons, car_mode, alarm, source, queue page (full screen), sleep sheet.
- Alarm "55 Hits" cover = Settings' songCoverProvider (fake sample cover); Settings is fixing it.

## In flight when the limit hit (builders may finish on their own)
- Builder on now_playing.dart: big Now Playing motion/size pass (brief items 1-13) + hooks: SmoothRing, FlightCover.forTrack, ModeToggle, UpNextPeek at f.y(1760), showQueue.
- Builder on mini_player.dart + queue: ModeToggle swap done; mini items left: #100 drag-follow, #143 crossfade/marquee, #165 shimmer, SerenePlayPauseIcon, heart, glow (`mini_player_glow`).

## Not done
- Waiting on Core codegen: #47 suggestedAfterQueue preview, #52 setRepeatCount.
- #135 buffered arc (no buffered position in snapshot). #27 cover shrink is in the NP pass.
- Phone turn not taken (Core's new .so not announced): profile 60 fps check, Terrapin lyrics (#11), widgets/tile on device, proof video, before/after side-by-sides (before set in app/build/screens/playing/before-r2/).
- Full test/ui/playing run at the end; motion grep counts after (before: Curves 8, InkWell 5, HapticFeedback 14, Duration(ms) 28).
- Setting keys sent to Settings: lyrics_preview, lyrics_high_contrast, lyrics_offsets, notif_like_button, lockscreen_cover_blur, lyrics_blur_cover, cover_spin, np_time_left; reads sleep_fade_seconds, mini_player_glow.
