# stats

Play events, totals with auto-scaling time, per-device split, tops, streaks,
heatmap, yearly recap. Build step A8. Implements `serene_types::traits::Stats`.

## Use

```rust
let stats = serene_stats::StatsService::new(library);          // Arc<dyn LibraryStore>
let stats = stats.with_clock(Arc::new(|| fixed_unix_ms));       // tests only
```

- `new(library: Arc<dyn LibraryStore>)` is the only wiring the Join chat needs.
  Default clock is `now_ms()`.
- `with_clock(Arc<dyn Fn() -> UnixMs + Send + Sync>)` replaces the clock used
  for Today / This week / This month / This year and the current streak.
- `serene_stats::format_duration(ms)` is also a free function.

Stats are computed on the fly from `LibraryStore::play_events(range, false)`.
Private plays are never counted (the store is asked without them, and any
private event that still comes back is dropped).

## How it works

- Query window per period: UTC window widened by 14 h each side, then an exact
  filter by each event's own local date (`tz_offset_min`). AllTime loads
  everything; Custom is exactly `[from, to)` on `started_at`.
- Calendar periods (ISO week, Monday start) compare each event's local date
  with "today" in that event's own offset.
- Track ids are resolved through the store (`tracks(&ids)` in one batch, falling
  back to `track(id)` if the batch skipped any), so ids merged into one track
  count together. Artists and albums are resolved the same way (`artist`,
  `album`) and keyed by the surviving id. Things that no longer resolve are
  skipped in tops but still counted in totals.
- Tops: plays desc, time desc, id asc; `rank` is 1-based.
- Heatmap: a play that crosses an hour boundary is split over the hours it
  covers; summed in ms, floored to minutes per cell at the end.
- `summary` and `recap` load events once; recap derives its year and "first
  ever play" from that single load.

## Judgement calls

- Artists in tops and in `new_artists_discovered`: main (non-featured) credits
  only.
- Genres come from `track.genres`; merged case-insensitively and trimmed, first
  seen spelling kept (oldest play first); blank genres skipped; a track that
  lists a genre twice counts once per play.
- Genre tie order uses the lower-cased name.
- Current streak: "today" is computed in the offset of the most recent play
  (no events: 0). Longest streak and streak days use each event's local date.
- Streaks and the summary's streaks are all-time, whatever the period.
- `top_month` is chosen on seconds (ties go to the earlier month), so a month
  with only sub-minute plays can still win while showing 0 minutes.
- A play belongs to the local day/month/hour it started in for totals, months
  and streaks; only the heatmap splits it across hours.
- Device name from `LibraryStore::devices()`, "Unknown device" if missing.
  Per-device ties keep device-id order.
- `Year { year }` out of chrono's range gives an empty result, not an error.
- Merged-track test uses `FakeLibraryStore::merge_entities`.
